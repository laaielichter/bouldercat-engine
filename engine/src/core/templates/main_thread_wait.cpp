/**************************************************************************/
/*  main_thread_wait.cpp                                                  */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "main_thread_wait.h"

#include "core/object/callable_mp.h"
#include "core/object/message_queue.h"
#include "core/os/mutex.h"
#include "core/os/semaphore.h"
#include "core/os/thread.h"
#include "core/templates/command_queue_mt.h"
#include "core/templates/local_vector.h"

#include <atomic>

static LocalVector<CommandQueueMT *> queues;
static std::atomic<uint32_t> waiting_depth{ 0 }; // How deep: a command that runs while waiting can wait too.
static Semaphore wake_up;

struct CallBatch {
	const Vector<Callable> &calls;
	Semaphore done;
};
static BinaryMutex calls_mutex;
static LocalVector<CallBatch *> call_batches;
static std::atomic<bool> calls_pending{ false };

void MainThreadWait::add_queue(CommandQueueMT *p_queue) {
	queues.push_back(p_queue);
}

void MainThreadWait::remove_queue(CommandQueueMT *p_queue) {
	queues.erase(p_queue);
}

bool MainThreadWait::is_needed() {
#ifdef THREADS_ENABLED
	if (!Thread::is_main_thread() || CommandQueueMT::is_flushing()) {
		return false; // While a queue is being emptied, that can't be done again from inside.
	}
	return true;
#else
	return false;
#endif
}

void MainThreadWait::notify() {
	if (Thread::is_main_thread()) {
		return; // Then it isn't asleep, and it looks again before it goes to sleep.
	}
	// Either this sees that the main thread waits, or the main thread sees the change when it looks before it sleeps.
	std::atomic_thread_fence(std::memory_order_seq_cst);
	if (unlikely(waiting_depth.load(std::memory_order_relaxed))) {
		wake_up.post();
	}
}

void MainThreadWait::_process_calls() {
	LocalVector<CallBatch *> batches;
	{
		MutexLock lock(calls_mutex);
		SWAP(batches, call_batches);
		calls_pending.store(false);
	}
	for (CallBatch *batch : batches) {
		for (const Callable &c : batch->calls) {
			c.call();
		}
		batch->done.post(); // From here on, the batch no longer exists.
	}
}

void MainThreadWait::call_on_main_thread(const Vector<Callable> &p_calls) {
	CallBatch batch{ p_calls, {} };
	{
		MutexLock lock(calls_mutex);
		call_batches.push_back(&batch);
		calls_pending.store(true);
	}
	MessageQueue::get_main_singleton()->push_callable(callable_mp_static(&MainThreadWait::_process_calls));
	notify();
	batch.done.wait();
}

bool MainThreadWait::_process_pending() {
	bool did_something = false;
	if (calls_pending.load()) {
		_process_calls();
		did_something = true;
	}
	for (uint32_t i = 0; i < queues.size(); i++) {
		if (queues[i]->is_pending()) {
			queues[i]->flush_all();
			did_something = true;
		}
	}
	return did_something;
}

void MainThreadWait::process_pending() {
	if (is_needed()) {
		_process_pending();
	}
}

void MainThreadWait::_wait(bool (*p_is_ready)(void *), void *p_userdata) {
	waiting_depth.fetch_add(1);
	std::atomic_thread_fence(std::memory_order_seq_cst);
	while (!p_is_ready(p_userdata)) {
		if (!_process_pending()) {
			wake_up.wait();
		}
	}
	if (waiting_depth.fetch_sub(1) == 1) {
		while (wake_up.try_wait()) {
		}
	}
}
