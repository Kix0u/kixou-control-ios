"""
Kixou Control Center - Low-Overhead Live Screen Streamer & Remote Touch Clicker
Captures screen frames using mss + Pillow with 0.0% idle overhead (only captures on demand).
Supports Wake & Peek, coordinate touch-to-click, and remote keyboard shortcuts.
"""

import io
import time
import ctypes
import logging
import threading
from typing import Optional, Tuple
import mss
from PIL import Image, ImageDraw

try:  # libjpeg-turbo encoder (optional; Pillow remains the fallback)
    import numpy as np
    import simplejpeg

    _SIMPLEJPEG = True
except Exception:  # pragma: no cover - exercised on installs without numpy
    np = None
    simplejpeg = None
    _SIMPLEJPEG = False

logger = logging.getLogger("Kixou.ScreenStreamer")

# ``mss`` instances are not thread-safe and creating one per frame costs a GDI
# handle + monitor enumeration. Each capture thread keeps its own instance.
_thread_local = threading.local()

# Win32 Mouse & Keyboard Constants
MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
MOUSEEVENTF_RIGHTDOWN = 0x0008
MOUSEEVENTF_RIGHTUP = 0x0010
MOUSEEVENTF_MOVE = 0x0001
MOUSEEVENTF_WHEEL = 0x0800
KEYEVENTF_KEYUP = 0x0002

VK_BACK = 0x08
VK_TAB = 0x09
VK_RETURN = 0x0D
VK_ESCAPE = 0x1B
VK_SPACE = 0x20
VK_MENU = 0x12  # Alt
VK_F4 = 0x73
VK_LWIN = 0x5B
VK_D = 0x44

# SendInput (Unicode text injection)
INPUT_KEYBOARD = 1
KEYEVENTF_UNICODE = 0x0004


class _MOUSEINPUT(ctypes.Structure):
    _fields_ = [
        ("dx", ctypes.c_long),
        ("dy", ctypes.c_long),
        ("mouseData", ctypes.c_ulong),
        ("dwFlags", ctypes.c_ulong),
        ("time", ctypes.c_ulong),
        ("dwExtraInfo", ctypes.c_void_p),
    ]


class _KEYBDINPUT(ctypes.Structure):
    _fields_ = [
        ("wVk", ctypes.c_ushort),
        ("wScan", ctypes.c_ushort),
        ("dwFlags", ctypes.c_ulong),
        ("time", ctypes.c_ulong),
        ("dwExtraInfo", ctypes.c_void_p),
    ]


class _HARDWAREINPUT(ctypes.Structure):
    _fields_ = [
        ("uMsg", ctypes.c_ulong),
        ("wParamL", ctypes.c_ushort),
        ("wParamH", ctypes.c_ushort),
    ]


class _INPUTUNION(ctypes.Union):
    _fields_ = [("mi", _MOUSEINPUT), ("ki", _KEYBDINPUT), ("hi", _HARDWAREINPUT)]


class _INPUT(ctypes.Structure):
    _fields_ = [("type", ctypes.c_ulong), ("union", _INPUTUNION)]


def _utf16_units(text: str) -> list:
    """Return UTF-16 code units, mapping newlines to a real Enter key."""
    data = text.replace("\r\n", "\n").replace("\r", "\n")
    encoded = data.encode("utf-16-le")
    units = [int.from_bytes(encoded[i : i + 2], "little") for i in range(0, len(encoded), 2)]
    return [VK_RETURN if unit == 0x0A else unit for unit in units]


def _clamp_monitor(monitor_idx: int, monitor_count: int) -> int:
    """Maps a requested monitor index onto ``mss``'s ``monitors`` list.

    Index 0 is the combined virtual desktop, 1..n are the physical screens.
    Anything negative or beyond the last screen falls back to the primary
    screen so a stale iOS picker can never crash or freeze the stream.
    """
    if monitor_count <= 0:
        return 0
    last = monitor_count - 1
    if monitor_idx <= 0:
        return 0
    if monitor_idx > last:
        return 1 if last >= 1 else 0
    return monitor_idx


def _get_mss():
    """Returns the calling thread's cached ``mss`` instance."""
    instance = getattr(_thread_local, "instance", None)
    if instance is None:
        instance = mss.MSS()
        _thread_local.instance = instance
    return instance


def _drop_mss() -> None:
    """Closes and forgets the thread-local capture context."""
    instance = getattr(_thread_local, "instance", None)
    if instance is not None:
        try:
            instance.close()
        except Exception:
            pass
    _thread_local.instance = None


def _downscale_image(img: Image.Image, target_width: int) -> Tuple[Image.Image, float]:
    """Downscales a frame, using ``Image.reduce`` for integer ratios.

    ``reduce`` is a box filter implemented in C and is noticeably faster than
    ``resize`` when the ratio is an integer (3840 -> 1280, 2560 -> 1280...).
    The returned scale maps original pixels to the final frame (cursor math).
    """
    if target_width <= 0 or img.width <= target_width:
        return img, 1.0

    scale = target_width / float(img.width)
    factor = img.width // target_width
    if factor >= 2 and img.width == target_width * factor:
        # Exact integer ratio: one C-level box filter, no second resize pass.
        return img.reduce(factor), scale

    target_height = max(1, int(img.height * (target_width / float(img.width))))
    return img.resize((target_width, target_height), Image.Resampling.BILINEAR), scale


def _encode_jpeg(img: Image.Image, quality: int) -> bytes:
    """Encodes an RGB frame with libjpeg-turbo when available."""
    if _SIMPLEJPEG:
        try:
            array = np.asarray(img, dtype=np.uint8)
            return simplejpeg.encode_jpeg(
                array,
                quality=int(quality),
                colorspace="RGB",
                colorsubsampling="444" if quality >= 90 else "420",
                fastdct=True,
                fastupsample=True,
            )
        except Exception as exc:
            logger.debug("simplejpeg encode failed (%s); falling back to Pillow.", exc)

    buf = io.BytesIO()
    # ``optimize=True`` adds a second compression pass for no visible gain.
    img.save(
        buf,
        format="JPEG",
        quality=int(quality),
        optimize=False,
        subsampling=0 if quality >= 90 else 2,
    )
    return buf.getvalue()


def _cursor_position() -> Optional[Tuple[int, int]]:
    """Returns the hardware cursor position in physical pixels."""
    try:

        class POINT(ctypes.Structure):
            _fields_ = [("x", ctypes.c_long), ("y", ctypes.c_long)]

        point = POINT()
        user32 = ctypes.windll.user32
        getter = getattr(user32, "GetPhysicalCursorPos", None) or user32.GetCursorPos
        if not getter(ctypes.byref(point)):
            return None
        return int(point.x), int(point.y)
    except Exception:
        return None


def _draw_remote_cursor(img: Image.Image, origin: Tuple[int, int], scale: float) -> None:
    """Paints a synthetic pointer on the captured frame.

    ``mss`` on Windows does not include the cursor in ``grab()`` (the
    ``with_cursor`` option is Linux-only in mss 10.x), so the streamer draws a
    small arrow at the real cursor position. It is drawn *after* resizing so it
    stays readable in the low-quality presets.
    """
    position = _cursor_position()
    if position is None:
        return
    x = (position[0] - origin[0]) * scale
    y = (position[1] - origin[1]) * scale
    if not (0 <= x < img.width and 0 <= y < img.height):
        return

    unit = 20.0 / 21.0
    shape = [
        (0.0, 0.0),
        (0.0, 20.0),
        (4.8, 15.2),
        (8.0, 21.0),
        (10.8, 19.6),
        (7.8, 14.0),
        (13.0, 14.0),
    ]
    points = [(int(round(x + px * unit)), int(round(y + py * unit))) for px, py in shape]
    halo = [(int(round(x + px * unit + 1)), int(round(y + py * unit + 1))) for px, py in shape]
    draw = ImageDraw.Draw(img)
    # A one-pixel black halo keeps the white arrow visible on any wallpaper.
    draw.polygon(halo, fill=(0, 0, 0))
    draw.polygon(points, fill=(255, 255, 255), outline=(0, 0, 0), width=1)


def _send_unicode_text(text: str) -> bool:
    """Types arbitrary Unicode text with SendInput (no SendKeys escaping).

    ``SendKeys`` treats ``+ ^ % ~ ( ) { } [ ]`` as control characters, so the
    old PowerShell fallback mangled common text. Unicode injection types the
    exact characters, including accents, and needs no extra process.
    """
    units = _utf16_units(text)
    if not units:
        return True
    user32 = ctypes.windll.user32
    chunk = 256
    for start in range(0, len(units), chunk):
        part = units[start : start + chunk]
        inputs = (_INPUT * (len(part) * 2))()
        index = 0
        for unit in part:
            for flags in (KEYEVENTF_UNICODE, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP):
                inputs[index].type = INPUT_KEYBOARD
                inputs[index].union.ki.wVk = 0
                inputs[index].union.ki.wScan = unit & 0xFFFF
                inputs[index].union.ki.dwFlags = flags
                inputs[index].union.ki.time = 0
                inputs[index].union.ki.dwExtraInfo = None
                index += 1
        sent = user32.SendInput(len(inputs), inputs, ctypes.sizeof(_INPUT))
        if sent != len(inputs):
            return False
    return True


class ScreenStreamer:
    """Manages on-demand screen capture, resolution downscaling, and Win32 input translation."""

    def __init__(self):
        self._last_capture_time = 0.0
        self._cached_frame_bytes: Optional[bytes] = None

    def get_monitors_info(self) -> list:
        """Returns the list of detected monitors from mss."""
        return _get_mss().monitors  # [0] = all combined, [1] = primary, [2] = secondary...

    def capture_frame(
        self, monitor_idx: int = 1, quality_preset: str = "medium", wake_and_peek: bool = False
    ) -> Tuple[bytes, str]:
        """
        Captures a frame on-demand and returns (image_bytes, mime_type).
        Handles D3 screen sleep with 'Wake & Peek' and graceful fallback placeholder.
        """
        if wake_and_peek:
            self._brief_display_wake()

        img = None
        origin: Tuple[int, int] = (0, 0)
        cursor_origin_valid = False
        try:
            sct = _get_mss()
            monitors = sct.monitors
            idx = _clamp_monitor(monitor_idx, len(monitors))
            bbox = monitors[idx]
            origin = (int(bbox["left"]), int(bbox["top"]))
            sct_img = sct.grab(bbox)
            img = Image.frombytes("RGB", sct_img.size, sct_img.bgra, "raw", "BGRX")
            cursor_origin_valid = True
        except Exception as e:
            _drop_mss()
            logger.debug(f"Direct mss capture failed ({e}), attempting Pillow fallback...")
            try:
                from PIL import ImageGrab

                img = ImageGrab.grab()
                origin = (0, 0)
                cursor_origin_valid = True
            except Exception as e2:
                logger.debug(f"Pillow ImageGrab failed ({e2}). Generating D3 standby placeholder.")
                img = self._generate_sleep_placeholder()

        # Apply quality & resolution presets
        target_width = 1280
        jpeg_quality = 70

        if quality_preset == "low":
            target_width = 854
            jpeg_quality = 50
        elif quality_preset == "medium":
            target_width = 1280
            jpeg_quality = 70
        elif quality_preset == "high":
            target_width = 1920
            jpeg_quality = 85

        img, scale = _downscale_image(img, target_width)

        # mss does not expose the Windows cursor, so paint it ourselves.
        if cursor_origin_valid:
            _draw_remote_cursor(img, origin, scale)

        self._cached_frame_bytes = _encode_jpeg(img, jpeg_quality)
        self._last_capture_time = time.time()

        if wake_and_peek:
            self._restore_display_sleep()

        return self._cached_frame_bytes, "image/jpeg"

    def _generate_sleep_placeholder(self) -> Image.Image:
        """Generates an OLED dark placeholder when screens are asleep in D3 mode."""
        img = Image.new("RGB", (1280, 720), color=(5, 7, 10))
        draw = ImageDraw.Draw(img)
        # Draw elegant standby banner
        draw.rectangle([340, 260, 940, 460], outline=(0, 240, 255), width=2)
        text1 = "KIXOU CONTROL CENTER - SCREEN D3 STANDBY"
        text2 = "Display buffer asleep to conserve power."
        text3 = "Tap [Peek Desktop] in Safari to capture active frame."
        draw.text((440, 310), text1, fill=(0, 240, 255))
        draw.text((470, 350), text2, fill=(142, 142, 147))
        draw.text((430, 390), text3, fill=(0, 255, 136))
        return img

    def _brief_display_wake(self) -> None:
        """Briefly wakes the GPU framebuffer to grab a live frame."""
        try:
            from core.peripheral_manager import HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, MONITOR_ON

            ctypes.windll.user32.SendMessageW(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, MONITOR_ON)
            ctypes.windll.user32.mouse_event(0x0001, 1, 0, 0, 0)
            ctypes.windll.user32.mouse_event(0x0001, -1, 0, 0, 0)
            time.sleep(0.3)
        except Exception:
            pass

    def _restore_display_sleep(self) -> None:
        """Restores physical monitor sleep after peek."""
        try:
            from core.peripheral_manager import HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, MONITOR_OFF

            ctypes.windll.user32.SendMessageW(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, MONITOR_OFF)
        except Exception:
            pass

    # -------------------------------------------------------------------------
    # Remote Touch & Mouse Clicker
    # -------------------------------------------------------------------------
    def click_at(
        self, x_pct: float, y_pct: float, button: str = "left", double: bool = False, monitor_idx: int = 1
    ) -> bool:
        """
        Translates percentage (0.0 to 100.0) coordinates from Safari into screen pixels
        and executes physical Win32 mouse click.
        """
        try:
            sct = _get_mss()
            monitors = sct.monitors
            idx = _clamp_monitor(monitor_idx, len(monitors))
            m = monitors[idx]

            pixel_x = int(m["left"] + (x_pct / 100.0) * m["width"])
            pixel_y = int(m["top"] + (y_pct / 100.0) * m["height"])

            user32 = ctypes.windll.user32
            user32.SetCursorPos(pixel_x, pixel_y)

            if button == "left":
                down, up = MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP
            elif button == "right":
                down, up = MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP
            else:
                down, up = MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP

            user32.mouse_event(down, 0, 0, 0, 0)
            user32.mouse_event(up, 0, 0, 0, 0)

            if double:
                time.sleep(0.08)
                user32.mouse_event(down, 0, 0, 0, 0)
                user32.mouse_event(up, 0, 0, 0, 0)

            logger.info(f"[+] Remote {button} click at ({pixel_x}, {pixel_y}) [{x_pct:.1f}%, {y_pct:.1f}%]")
            return True
        except Exception as e:
            logger.error(f"Click translation error: {e}")
            return False

    # -------------------------------------------------------------------------
    # Remote Keyboard Shortcuts & Text Input
    # -------------------------------------------------------------------------
    def send_key_shortcut(self, key_action: str) -> bool:
        """Executes common remote shortcuts (enter, esc, alt_f4, win_d, etc.)."""
        try:
            user32 = ctypes.windll.user32
            k = key_action.lower()

            if k == "enter":
                user32.keybd_event(VK_RETURN, 0, 0, 0)
                user32.keybd_event(VK_RETURN, 0, KEYEVENTF_KEYUP, 0)
            elif k == "esc":
                user32.keybd_event(VK_ESCAPE, 0, 0, 0)
                user32.keybd_event(VK_ESCAPE, 0, KEYEVENTF_KEYUP, 0)
            elif k == "space":
                user32.keybd_event(VK_SPACE, 0, 0, 0)
                user32.keybd_event(VK_SPACE, 0, KEYEVENTF_KEYUP, 0)
            elif k == "backspace":
                user32.keybd_event(VK_BACK, 0, 0, 0)
                user32.keybd_event(VK_BACK, 0, KEYEVENTF_KEYUP, 0)
            elif k == "tab":
                user32.keybd_event(VK_TAB, 0, 0, 0)
                user32.keybd_event(VK_TAB, 0, KEYEVENTF_KEYUP, 0)
            elif k == "alt_f4":
                user32.keybd_event(VK_MENU, 0, 0, 0)
                user32.keybd_event(VK_F4, 0, 0, 0)
                user32.keybd_event(VK_F4, 0, KEYEVENTF_KEYUP, 0)
                user32.keybd_event(VK_MENU, 0, KEYEVENTF_KEYUP, 0)
            elif k == "win_d":
                user32.keybd_event(VK_LWIN, 0, 0, 0)
                user32.keybd_event(VK_D, 0, 0, 0)
                user32.keybd_event(VK_D, 0, KEYEVENTF_KEYUP, 0)
                user32.keybd_event(VK_LWIN, 0, KEYEVENTF_KEYUP, 0)
            else:
                logger.debug(f"Unknown key shortcut: {key_action!r}")
                return False
            return True
        except Exception as e:
            logger.error(f"Key shortcut error: {e}")
            return False

    # -------------------------------------------------------------------------
    # Trackpad (relative pointer), buttons, wheel & display topology
    # -------------------------------------------------------------------------
    def move_relative(self, dx: float, dy: float) -> bool:
        """Moves the hardware cursor relatively (trackpad mode)."""
        try:

            class POINT(ctypes.Structure):
                _fields_ = [("x", ctypes.c_long), ("y", ctypes.c_long)]

            point = POINT()
            user32 = ctypes.windll.user32
            if not user32.GetCursorPos(ctypes.byref(point)):
                return False
            user32.SetCursorPos(int(point.x + dx), int(point.y + dy))
            return True
        except Exception as exc:
            logger.debug(f"Relative move error: {exc}")
            return False

    def click_current(self, button: str = "left") -> bool:
        """Clicks at the current cursor position (trackpad tap)."""
        try:
            user32 = ctypes.windll.user32
            if button == "right":
                down, up = MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP
            else:
                down, up = MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP
            user32.mouse_event(down, 0, 0, 0, 0)
            user32.mouse_event(up, 0, 0, 0, 0)
            return True
        except Exception as exc:
            logger.debug(f"Click current error: {exc}")
            return False

    def mouse_button(self, button: str = "left", pressed: bool = True) -> bool:
        """Presses or releases a mouse button (drag & drop support)."""
        try:
            user32 = ctypes.windll.user32
            if button == "right":
                flag = MOUSEEVENTF_RIGHTDOWN if pressed else MOUSEEVENTF_RIGHTUP
            else:
                flag = MOUSEEVENTF_LEFTDOWN if pressed else MOUSEEVENTF_LEFTUP
            user32.mouse_event(flag, 0, 0, 0, 0)
            return True
        except Exception as exc:
            logger.debug(f"Mouse button error: {exc}")
            return False

    def scroll(self, clicks: float) -> bool:
        """Scrolls the wheel. Positive = up, negative = down (1 click = 120)."""
        try:
            amount = int(max(-20.0, min(20.0, clicks)) * 120)
            ctypes.windll.user32.mouse_event(MOUSEEVENTF_WHEEL, 0, 0, amount, 0)
            return True
        except Exception as exc:
            logger.debug(f"Scroll error: {exc}")
            return False

    def set_display_mode(self, mode: str) -> bool:
        """Windows projection modes: extend, clone, internal, external."""
        mode = (mode or "").lower()
        flags = {
            "extend": "/extend",
            "clone": "/clone",
            "duplicate": "/clone",
            "internal": "/internal",
            "external": "/external",
        }
        flag = flags.get(mode)
        if not flag:
            return False
        try:
            import subprocess

            subprocess.run(["DisplaySwitch.exe", flag], check=False, timeout=8)
            logger.info(f"[+] Display topology set to {mode}.")
            return True
        except Exception as exc:
            logger.warning(f"DisplaySwitch error: {exc}")
            return False

    def send_text_string(self, text: str) -> bool:
        """Types a string of text remotely (Unicode SendInput, then fallbacks)."""
        if not text:
            return True
        try:
            if _send_unicode_text(text):
                return True
        except Exception as exc:
            logger.debug(f"Unicode SendInput failed ({exc}), trying fallbacks...")
        try:
            import pyautogui  # fallback if installed

            pyautogui.write(text, interval=0.01)
            return True
        except Exception:
            # Last resort: PowerShell SendKeys. Escape PowerShell string
            # metacharacters first, then SendKeys' own control characters
            # (+ ^ % ~ ( ) { } [ ]) so ordinary text is typed literally.
            try:
                escaped = text.replace("`", "``").replace("$", "`$").replace('"', '`"')
                for char in ("+", "^", "%", "~", "(", ")", "{", "}", "[", "]"):
                    escaped = escaped.replace(char, "{" + char + "}")
                ps = (
                    "Add-Type -AssemblyName System.Windows.Forms; "
                    f'[System.Windows.Forms.SendKeys]::SendWait("{escaped}")'
                )
                import subprocess

                subprocess.run(["powershell", "-NoProfile", "-Command", ps], check=False)
                return True
            except Exception as e:
                logger.error(f"Send text error: {e}")
                return False


# Singleton instance
screen_streamer = ScreenStreamer()
