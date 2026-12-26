/**************************************************************************/
/*  bc_recording.cpp                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_recording.h"

#include "core/os/memory.h"
#include "core/os/bc_cores.h"
#include "core/os/spin_lock.h"
#include "core/string/ustring.h"

#include <thread>

bool BcRecordingCrew::_grab(Task *p_task) {
	uint32_t expected = Task::STATE_WAIT;
	return p_task->state.compare_exchange_strong(expected, Task::STATE_BUSY, std::memory_order_acq_rel);
}

void BcRecordingCrew::_thread(void *p_crew) {
	BcRecordingCrew *crew = static_cast<BcRecordingCrew *>(p_crew);
	Thread::set_name(String("BC Recording"));
	BcCores::role(BcCores::ROLE_RECORDING);

	while (true) {
		crew->semaphore.wait();
		if (crew->stop.is_set()) {
			return;
		}

		Task *task = nullptr;
		{
			MutexLock lock(crew->mutex);
			if (crew->queue_begin < crew->queue.size()) {
				task = crew->queue[crew->queue_begin++];
				// Grab it under the lock: after that the owner may reuse the task as soon as it's done.
				if (!_grab(task)) {
					task = nullptr;
				}
			}
			if (crew->queue_begin == crew->queue.size()) {
				crew->queue.clear();
				crew->queue_begin = 0;
			}
		}

		if (task) {
			task->perform();
			task->state.store(Task::STATE_READY, std::memory_order_release);
		}
	}
}

void BcRecordingCrew::begin(uint32_t p_count) {
	if (spinning()) {
		return;
	}
	stop.clear();
	for (uint32_t i = 0; i < p_count; i++) {
		Thread *thread = memnew(Thread);
		Thread::Settings setting;
		setting.priority = Thread::PRIORITY_HIGH;
		thread->start(&BcRecordingCrew::_thread, this, setting);
		threads.push_back(thread);
	}
}

void BcRecordingCrew::finish() {
	if (!spinning()) {
		return;
	}
	stop.set();
	semaphore.post(threads.size());
	for (Thread *thread : threads) {
		thread->wait_to_finish();
		memdelete(thread);
	}
	threads.clear();
	queue.clear();
	queue_begin = 0;
}

void BcRecordingCrew::give(Task *p_task) {
	p_task->state.store(Task::STATE_WAIT, std::memory_order_release);
	if (!spinning()) {
		return; // wait() does it itself then.
	}
	{
		MutexLock lock(mutex);
		queue.push_back(p_task);
	}
	semaphore.post();
}

void BcRecordingCrew::wait(Task *p_task) {
	if (_grab(p_task)) {
		p_task->perform();
		p_task->state.store(Task::STATE_READY, std::memory_order_release);
		return;
	}
	uint32_t rounds = 0;
	while (p_task->state.load(std::memory_order_acquire) != Task::STATE_READY) {
		if (++rounds < 2000) {
			_cpu_pause();
		} else {
			std::this_thread::yield();
		}
	}
}
