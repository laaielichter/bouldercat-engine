"""A game for Android without Java and without Android Studio, and trying it on a phone.

Godot puts the game together by itself. Only the signature comes from a program of Google, and this makes the same one: the
APK Signature Scheme v2 (https://source.android.com/docs/security/features/apksigning/v2), with RSA and SHA-256.
"""

from __future__ import annotations

import base64
import hashlib
import math
import os
import re
import secrets
import shutil
import struct
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, NamedTuple

from . import engine
from .result import Result, Stop

STARTS_IN, PLAYS = 90, 5  # Seconds that a game gets to start on a phone, and that it plays before the picture is made.
_SDK = {"win32": "~/AppData/Local/Android/Sdk", "darwin": "~/Library/Android/sdk"}.get(sys.platform, "~/Android/Sdk")
_NETWORK = re.compile(r"\b(HTTPRequest|HTTPClient|ENet\w+|WebSocket\w+|WebRTC\w+|StreamPeerT\w+|PacketPeerUDP|TCPServer|UDPServer|UPNP)\b")
_FINGERS = re.compile(r"TouchScreenButton|VirtualJoystick|InputEventScreen|InputEventMouse|is_touchscreen_available")

_RSA = "1.2.840.113549.1.1.1"
_SHA256_WITH_RSA = "1.2.840.113549.1.1.11"
_COMMON_NAME = "2.5.4.3"


class Key(NamedTuple):
    n: int
    e: int
    d: int
    p: int
    q: int
    certificate: bytes


# --------------------------------------------------------------------------------------------------------------------------
# DER, the way in which keys and certificates are written


def _der(tag: int, *parts: bytes) -> bytes:
    body = b"".join(parts)
    size = bytes([len(body)]) if len(body) < 128 else (lambda raw: bytes([0x80 | len(raw)]) + raw)(len(body).to_bytes((len(body).bit_length() + 7) // 8, "big"))
    return bytes([tag]) + size + body


def _number(value: int) -> bytes:
    return _der(0x02, value.to_bytes(value.bit_length() // 8 + 1, "big"))


def _name(dotted: str) -> bytes:
    first, second, *rest = map(int, dotted.split("."))
    out = bytes([first * 40 + second])
    for part in rest:
        digits = [part & 127]
        while part := part >> 7:
            digits.insert(0, part & 127 | 128)
        out += bytes(digits)
    return _der(0x06, out)


def _list(*parts: bytes) -> bytes:
    return _der(0x30, *parts)


def _parts(data: bytes) -> list[tuple[int, bytes]]:
    """What is in a list: the kind and the content of each."""
    found, at = [], 0
    while at < len(data):
        tag, size, at = data[at], data[at + 1], at + 2
        if size & 128:
            count = size & 127
            size, at = int.from_bytes(data[at:at + count], "big"), at + count
        if at + size > len(data):
            raise ValueError("it ends too early")
        found.append((tag, data[at:at + size]))
        at += size
    return found


# --------------------------------------------------------------------------------------------------------------------------
# The key


def _is_prime(n: int) -> bool:
    if any(n % small == 0 for small in (3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37)):
        return False
    odd, twos = n - 1, 0
    while odd % 2 == 0:
        odd, twos = odd // 2, twos + 1
    for _ in range(40):
        x = pow(secrets.randbelow(n - 3) + 2, odd, n)
        if x in (1, n - 1):
            continue
        for _ in range(twos - 1):
            x = x * x % n
            if x == n - 1:
                break
        else:
            return False
    return True


def _prime(bits: int) -> int:
    while True:
        n = secrets.randbits(bits) | 3 << bits - 2 | 1  # Two bits at the top, so that the product has all its bits.
        if math.gcd(n - 1, 65537) == 1 and _is_prime(n):
            return n


def new_key(owner: str, bits: int = 2048) -> Key:
    e = 65537
    p, q = _prime(bits // 2), _prime(bits // 2)
    n, d = p * q, pow(e, -1, math.lcm(p - 1, q - 1))
    key = Key(n, e, d, p, q, b"")
    kind = _list(_name(_SHA256_WITH_RSA), _der(0x05))
    who = _list(_der(0x31, _list(_name(_COMMON_NAME), _der(0x0C, owner.encode()[:64].decode("utf-8", "ignore").encode()))))
    now = time.gmtime()
    # Valid for 30 years. Android asks this of nobody when a game is installed, but stores want 25.
    dates = _list(_der(0x17, time.strftime("%y%m%d000000Z", now).encode()), _der(0x18, f"{now.tm_year + 30}0101000000Z".encode()))
    body = _list(_der(0xA0, _number(2)), _number(secrets.randbits(120) | 1), kind, who, dates, who, public(key))
    return key._replace(certificate=_list(body, kind, _der(0x03, b"\0", sign_bytes(key, body))))


def public(key: Key) -> bytes:
    return _list(_list(_name(_RSA), _der(0x05)), _der(0x03, b"\0", _list(_number(key.n), _number(key.e))))


def sign_bytes(key: Key, data: bytes) -> bytes:
    size = (key.n.bit_length() + 7) // 8
    digest = _list(_list(_name("2.16.840.1.101.3.4.2.1"), _der(0x05)), _der(0x04, hashlib.sha256(data).digest()))
    padded = int.from_bytes(b"\0\1" + b"\xff" * (size - len(digest) - 3) + b"\0" + digest, "big")
    # In two halves, which is four times as fast.
    a, b = pow(padded, key.d % (key.p - 1), key.p), pow(padded, key.d % (key.q - 1), key.q)
    done = b + key.q * ((a - b) * pow(key.q, -1, key.p) % key.p)
    if pow(done, key.e, key.n) != padded:
        raise ValueError("the numbers in the key don't belong together")
    return done.to_bytes(size, "big")


def _pem(kind: str, data: bytes) -> str:
    text = base64.b64encode(data).decode()
    return f"-----BEGIN {kind}-----\n" + "\n".join(text[i:i + 64] for i in range(0, len(text), 64)) + f"\n-----END {kind}-----\n"


def write_key(key: Key, path: Path) -> None:
    """In the format that openssl and Java can read too."""
    numbers = _list(*map(_number, (0, key.n, key.e, key.d, key.p, key.q, key.d % (key.p - 1), key.d % (key.q - 1), pow(key.q, -1, key.p))))
    text = _pem("PRIVATE KEY", _list(_number(0), _list(_name(_RSA), _der(0x05)), _der(0x04, numbers))) + _pem("CERTIFICATE", key.certificate)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="ascii") as file:
        file.write(text)


def read_key(path: Path) -> Key:
    try:
        text = path.read_text(encoding="ascii", errors="replace")
    except OSError as e:
        raise Stop("usage", f"The key {path} can't be read: {e}", exit_code=2) from None
    found = {kind: base64.b64decode(re.sub(r"\s", "", body)) for kind, body in re.findall(r"-----BEGIN ([A-Z ]+)-----\n(.*?)-----END", text, re.DOTALL)}
    try:
        if "PRIVATE KEY" in found:
            numbers = _parts(_parts(found["PRIVATE KEY"])[0][1])[2][1]
        else:
            numbers = found["RSA PRIVATE KEY"]
        _, n, e, d, p, q, *_ = (int.from_bytes(value, "big") for _, value in _parts(_parts(numbers)[0][1]))
        if p * q != n:
            raise ValueError("no RSA key")
        return Key(n, e, d, p, q, found["CERTIFICATE"])
    except (KeyError, ValueError, IndexError):
        raise Stop("usage", f"{path} is no key for Android: it needs an RSA key and a certificate, as text (PEM) and without a password.", "From a .p12 file: openssl pkcs12 -in my.p12 -out my.pem -nodes. From a .jks file first: keytool -importkeystore -srckeystore my.jks -destkeystore my.p12 -deststoretype pkcs12.", 2) from None


# --------------------------------------------------------------------------------------------------------------------------
# The signature


def _sized(*parts: bytes) -> bytes:
    body = b"".join(parts)
    return struct.pack("<I", len(body)) + body


def sign(apk: Path, key: Key) -> None:
    data = apk.read_bytes()
    end = data.rfind(b"PK\5\6")
    size, start = struct.unpack_from("<II", data, end + 12)
    if end < 0 or start + size != end:
        raise Stop("export_failed", "What the engine made is no archive that can be signed.", exit_code=1)
    digests = []
    # While this is computed, the end of the archive says that the list of files begins where the signature will be: at start.
    for section in (memoryview(data)[:start], memoryview(data)[start:end], memoryview(data)[end:]):
        for at in range(0, len(section), 1 << 20):
            piece = section[at:at + (1 << 20)]
            digests.append(hashlib.sha256(b"\xa5" + struct.pack("<I", len(piece)) + piece).digest())
    top = hashlib.sha256(b"\x5a" + struct.pack("<I", len(digests)) + b"".join(digests)).digest()
    kind = struct.pack("<I", 0x0103)  # RSA with SHA-256.
    signed = _sized(_sized(kind, _sized(top))) + _sized(_sized(key.certificate)) + _sized()
    signer = _sized(signed) + _sized(_sized(kind, _sized(sign_bytes(key, signed)))) + _sized(public(key))
    value = _sized(_sized(signer))
    block = struct.pack("<QI", len(value) + 4, 0x7109871A) + value
    size_of_block = struct.pack("<Q", len(block) + 24)
    block = size_of_block + block + size_of_block + b"APK Sig Block 42"
    with apk.open("wb") as file:
        file.write(data[:start] + block + data[start:end + 16] + struct.pack("<I", start + len(block)) + data[end + 20:])


# --------------------------------------------------------------------------------------------------------------------------
# What goes to Godot


def pretend_tools(folder: Path) -> str:
    """Godot wants to see Java and the tools of Google, also when it doesn't use them. These are empty files with their names.
    Returns the settings of the editor that lead there."""
    program, script = (".exe", ".bat") if os.name == "nt" else ("", "")
    for name in (f"java/bin/java{program}", f"sdk/platform-tools/adb{program}", f"sdk/build-tools/36.1.0/apksigner{script}", "sdk/platforms/android-36/empty", "sdk/cmdline-tools/latest/empty", "none.keystore"):
        (folder / name).parent.mkdir(parents=True, exist_ok=True)
        (folder / name).touch()
    places = {"java_sdk_path": "java", "android_sdk_path": "sdk", "debug_keystore": "none.keystore"}
    return '[gd_resource type="EditorSettings" format=3]\n\n[resource]\n' + "".join(f'export/android/{name} = "{(folder / place).as_posix()}"\n' for name, place in places.items())


def options(result: Result, copy: Path, place: Path, about: dict[str, str], size: tuple[int, int], engine_path: str) -> dict[str, Any]:
    """The settings of the export, for a copy of the project. What a phone can't do with this game becomes a warning."""
    file = copy / "project.godot"
    settings = file.read_text(encoding="utf-8", errors="replace")
    width, height = size
    texts = [p.read_text(encoding="utf-8", errors="replace") for p in copy.rglob("*") if p.suffix in (".gd", ".tscn", ".tres") and not {".godot", "tests"} & set(p.relative_to(copy).parts)]
    if "import_etc2_astc=true" not in settings:  # Phones can't read the packed pictures of a computer. Godot asks for this.
        line = "textures/vram_compression/import_etc2_astc=true\n"
        settings = settings.replace("\n[rendering]\n", f"\n[rendering]\n\n{line}", 1) if "\n[rendering]\n" in settings else f"{settings}\n[rendering]\n\n{line}"

    if height > width and "window/handheld/orientation" not in settings:
        result.problem("phone_orientation", "The game is higher than it is wide, but a phone is told to hold it on its side.", file="res://project.godot", hint='Add window/handheld/orientation=1 under [display]. 1 is upright, 6 is both ways up.', severity="warning")
    own_keys = settings.partition("\n[input]\n")[2].partition("\n[")[0]
    if own_keys and not _FINGERS.search(own_keys + "".join(texts)):
        result.problem("phone_no_touch", "The game listens to keys, and nothing in it to fingers. A phone has no keys.", hint="Put a TouchScreenButton with an action on the screen, or read InputEventScreenTouch: './bouldercat docs fingers'.", severity="warning")

    icon = _icon(copy, about["icon"])
    if icon is None:
        icon = engine.ENGINE / "branding" / "icon.svg"
        settings = settings.replace("\n[application]\n", f'\n[application]\n\nconfig/icon="{icon.as_posix()}"\n', 1)
        result.problem("no_icon", "The game has no icon, so on the phone it gets the one of Bouldercat Engine.", file="res://project.godot", hint='Make a square picture and add config/icon="res://icon.png" under [application].', severity="warning")
    file.write_text(settings, encoding="utf-8")
    layers = place / "front.png", place / "back.png"
    (place / "empty").mkdir()
    made = engine.work([engine_path, "--headless", "--script", str(engine.REPO / "runtime" / "icons.gd"), "--", str(icon), *map(str, layers)], 60, place / "empty").returncode == 0

    numbers = [min(int(n), 999) for n in re.findall(r"\d+", about["version"])[:3]] + [0, 0, 0]
    return {
        "architectures/armeabi-v7a": True, "architectures/arm64-v8a": True, "architectures/x86_64": True,
        "package/unique_name": about["id"], "package/signed": False,
        "version/code": max(numbers[0] * 1000000 + numbers[1] * 1000 + numbers[2], 1),  # An update needs a higher one.
        "permissions/internet": any(map(_NETWORK.search, texts)), "permissions/vibrate": any("vibrate_handheld" in text for text in texts),
        **({"launcher_icons/adaptive_foreground_432x432": layers[0].as_posix(), "launcher_icons/adaptive_background_432x432": layers[1].as_posix()} if made else {}),
    }


def _icon(copy: Path, given: str) -> Path | None:
    if given.startswith("uid://"):  # The engine remembers in the .import file which picture this is.
        given = next((f"res://{p.relative_to(copy).as_posix()[:-len('.import')]}" for p in copy.rglob("*.import") if f'uid="{given}"' in p.read_text(encoding="utf-8", errors="replace")), "")
    path = copy / given.removeprefix("res://")
    return path if given and path.is_file() else None


# --------------------------------------------------------------------------------------------------------------------------
# On a phone


def phone() -> str:
    """The program that talks to the one phone or emulator that is connected."""
    program = "adb.exe" if os.name == "nt" else "adb"
    places = [Path(home).expanduser() / "platform-tools" / program for home in (os.environ.get("ANDROID_HOME"), os.environ.get("ANDROID_SDK_ROOT"), _SDK) if home]
    adb = next((str(p) for p in places if p.is_file()), None) or shutil.which("adb")
    if adb is None:
        raise Stop("adb_not_found", "There is no adb, the free program of Google that puts a game on a phone.", "Install the Android SDK Platform-Tools (https://developer.android.com/tools/releases/platform-tools), or set ANDROID_HOME. Without --install the game is made anyway.")
    lines = _call(adb, "devices")[0].splitlines()
    found = {words[0]: words[1] for line in lines if len(words := line.split("\t")) == 2}
    wanted = os.environ.get("ANDROID_SERIAL")  # adb itself listens to this too.
    ready = [name for name, state in found.items() if state == "device" and wanted in (None, "", name)]
    if len(ready) != 1:
        there = ", ".join(f"{name} ({state})" for name, state in found.items()) or "none"
        raise Stop("no_phone", f"--install needs one phone or emulator that is ready. Connected now: {there}.", "Connect a phone with USB debugging on and allow this computer on its screen, or start an emulator. With more than one, set ANDROID_SERIAL to the name of the right one.")
    return adb


def _call(adb: str, *words: str, seconds: float = 60) -> tuple[str, bytes]:
    try:
        done = subprocess.run([adb, *words], stdin=subprocess.DEVNULL, capture_output=True, timeout=seconds)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Stop("no_phone", f"adb {words[0]} got no answer: {e}", "Is the phone still connected?") from None
    return (done.stdout + done.stderr).decode("utf-8", "replace"), done.stdout


def look(result: Result, adb: str, apk: Path, name: str, picture: Path, log: Any) -> bool:
    """Puts the game on the phone, plays it for a few seconds and tells what happened. The game stays there."""
    said, _ = _call(adb, "install", "-r", str(apk), seconds=600)
    if "Success" not in said:
        reason = re.search(r"INSTALL_\w+", said)
        hint = {
            "INSTALL_FAILED_UPDATE_INCOMPATIBLE": f"The game on it was signed with another key. Pass that one with --key, or take the old game off, with everything it saved: adb uninstall {name}",
            "INSTALL_FAILED_VERSION_DOWNGRADE": f"A later version is on it. Raise config/version in project.godot, or take the old one off, with everything it saved: adb uninstall {name}",
        }.get(reason[0] if reason else "", "")
        result.problem("phone_refused", f"The phone didn't take the game: {said.strip()[-300:]}", hint=hint)
        return False
    since = _call(adb, "shell", "date", "+%s")[0].strip()

    def lines() -> list[str]:
        return _call(adb, "logcat", "-d", "-v", "raw", "-T", f"{since}.000", "-s", "godot:V", "AndroidRuntime:E", "DEBUG:F", "libc:F")[0].splitlines()

    _call(adb, "shell", "input", "keyevent", "KEYCODE_WAKEUP")
    _call(adb, "shell", "monkey", "-p", name, "-c", "android.intent.category.LAUNCHER", "1")
    began, drawn = time.monotonic(), None
    while drawn is None and time.monotonic() - began < STARTS_IN:
        time.sleep(1)
        drawn = next((line for line in lines() if re.match(r"(Vulkan|OpenGL API) .* - Using Device", line)), None)
        if time.monotonic() - began > 10 and not _call(adb, "shell", "pidof", name)[0].strip():
            break
    time.sleep(PLAYS)
    alive = bool(_call(adb, "shell", "pidof", name)[0].strip())
    seen = _call(adb, "exec-out", "screencap", "-p")[1]
    for line in lines():
        log.feed(line)
    log.close()
    if not alive or drawn is None:
        result.problem("export_doesnt_run", "The game stopped by itself on the phone." if not alive else f"The game drew nothing on the phone within {STARTS_IN} seconds.", hint="See data.log_tail.")
        result.data["log_tail"] = log.tail[-30:]
    else:
        result.data["drawn_with"] = drawn
    if seen.startswith(b"\x89PNG"):
        picture.parent.mkdir(parents=True, exist_ok=True)
        picture.write_bytes(seen)
        result.data["picture"] = str(picture)
    _call(adb, "shell", "am", "force-stop", name)
    return True
