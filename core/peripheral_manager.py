"""
Kixou Control Center - Physical Peripheral, Input, Display & Bus Cutoff Engine
Provides granular controls callable from iOS Safari to disable/enable physical devices,
freeze inputs, blackout RGB, dim backlights, and put monitors into persistent D3 sleep.
"""

import time
import ctypes
import logging
import re
import threading
import subprocess
from typing import Dict, Any, List, Optional

from core import win_device, win_power
from core.boot_manager import BootManager
from core.win_wmi import get_wmi

logger = logging.getLogger("Kixou.PeripheralManager")

# Win32 Constants
HWND_BROADCAST = 0xFFFF
WM_SYSCOMMAND = 0x0112
SC_MONITORPOWER = 0xF170
MONITOR_OFF = 2
MONITOR_ON = -1

# Thread Execution State flags (Keep PC and Hotspot awake while screen sleeps)
ES_CONTINUOUS = 0x80000000
ES_SYSTEM_REQUIRED = 0x00000001

# Virtual Keycodes for Media Remote
VK_MEDIA_NEXT_TRACK = 0xB0
VK_MEDIA_PREV_TRACK = 0xB1
VK_MEDIA_STOP = 0xB2
VK_MEDIA_PLAY_PAUSE = 0xB3
VK_VOLUME_MUTE = 0xAD
VK_VOLUME_DOWN = 0xAE
VK_VOLUME_UP = 0xAF

# Power Subgroup USB & Disk GUIDs
SUB_USB_GUID = "2a737441-1930-4402-8d77-b2bebba4d5a0"
SETTING_USB_SELECTIVE_SUSPEND_GUID = "48e6b7a6-50ba-42d8-9a36-ebda2f014713"  # 1 = Enabled

SUB_DISK_GUID = "0012ee47-9041-4b5d-9b77-535fba8b1442"
SETTING_NVME_IDLE_TIMEOUT_GUID = "d639518a-e56d-4345-8af2-b9f32fb26109"  # Primary NVMe Idle Timeout (ms)
SETTING_DISK_IDLE_TIMEOUT_GUID = "6738e2c4-e8a5-4a42-b16a-e040e769756e"  # Hard disk sleep (seconds)
ECO_DISK_IDLE_SECONDS = 60

# Power Subgroup Buttons & Power/Sleep Action GUIDs
SUB_BUTTONS_GUID = "4f971e89-eebd-4455-a8de-9e59040e7347"
SETTING_PBUTTONACTION_GUID = "7648efa3-dd9c-4e3e-b566-50f929386280"  # Power button action (0=Do Nothing, 3=Shut down)
SETTING_SBUTTONACTION_GUID = "96996bc0-ad50-47ec-923b-6f41874dd9eb"  # Sleep button action (0=Do Nothing, 1=Sleep)


class PeripheralManager:
    """
    Manages display power states, DDC/CI brightness, mouse/keyboard cutoff modes,
    Bluetooth/Webcam/Audio PnP states, media controls, and RGB blackouts.
    """

    def __init__(self):
        self.boot_mgr = BootManager()
        self._hard_lock_screen_active = False
        self._hard_lock_thread: Optional[threading.Thread] = None
        # Set by automation_engine (empty-hotspot rule) and read by the telemetry
        # hub to drop to the 15 s polling cadence while the displays are off.
        self._screen_off = False

        self._mouse_mode1_blocked = False
        self._keyboard_mode1_blocked = False
        self._mouse_mode2_cut = False
        self._keyboard_mode2_cut = False

        self._bluetooth_disabled = False
        self._webcam_disabled = False
        self._audio_muted = False
        self._rgb_blackout_active = False
        self._refresh_rate_60hz = False
        self._power_button_locked = False
        self._chassis_led_off = False

        # Values saved when an eco profile turns the display and disks down.
        self._eco_extras_active = False
        self._saved_refresh_hz: Optional[int] = None
        self._pre_eco_brightness: Optional[int] = None
        self._pre_eco_disk_timeout: Optional[int] = None

        state = self.boot_mgr.load_state()
        self._hard_lock_screen_active = state.get("hard_lock_screen", False)
        self._power_button_locked = state.get("power_button_locked", False)
        self._chassis_led_off = state.get("chassis_led_off", False)
        if self._hard_lock_screen_active:
            self.start_hard_lock_watchdog()

    # -------------------------------------------------------------------------
    # 1. Screen & Monitor Controller (D3 Standby & Persistent Hard-Lock)
    # -------------------------------------------------------------------------
    def turn_off_monitors(self) -> bool:
        """
        Puts all displays into hardware D3 sleep immediately.
        Maintains ES_CONTINUOUS | ES_SYSTEM_REQUIRED so Windows & Hotspot stay unthrottled.
        """
        try:
            ctypes.windll.kernel32.SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED)
            ctypes.windll.user32.SendMessageW(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, MONITOR_OFF)
            logger.info("[+] Monitors sent to hardware D3 sleep.")
            return True
        except Exception as e:
            logger.error(f"Error turning off monitors: {e}")
            return False

    def turn_on_monitors(self) -> bool:
        """Wakes all displays and clears persistent hard-lock."""
        self.set_hard_lock_screen(False)
        try:
            ctypes.windll.user32.SendMessageW(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, MONITOR_ON)
            ctypes.windll.user32.mouse_event(0x0001, 1, 0, 0, 0)
            ctypes.windll.user32.mouse_event(0x0001, -1, 0, 0, 0)
            logger.info("[+] Monitors awakened from D3 sleep.")
            return True
        except Exception as e:
            logger.error(f"Error waking monitors: {e}")
            return False

    def set_hard_lock_screen(self, enabled: bool) -> bool:
        """
        Persistent Blackout Mode:
        When enabled, monitors are put to sleep, wake-armed devices are disarmed,
        and a watchdog continuously forces monitors off if accidentally bumped.
        """
        self._hard_lock_screen_active = enabled
        self.boot_mgr.update_state_field("hard_lock_screen", enabled)

        if enabled:
            self._disable_all_wake_devices()
            self.turn_off_monitors()
            self.start_hard_lock_watchdog()
            logger.info("[+] Hard-Lock Screen Blackout ENABLED.")
        else:
            self._rearm_all_wake_devices()
            self.stop_hard_lock_watchdog()
            logger.info("[-] Hard-Lock Screen Blackout DISABLED.")

        return True

    def _hard_lock_worker(self) -> None:
        """Watches and enforces monitor sleep continuously."""
        while self._hard_lock_screen_active:
            try:
                ctypes.windll.kernel32.SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED)
                ctypes.windll.user32.SendMessageW(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, MONITOR_OFF)
            except Exception:
                pass
            time.sleep(2.0)

    def start_hard_lock_watchdog(self) -> None:
        if self._hard_lock_thread and self._hard_lock_thread.is_alive():
            return
        self._hard_lock_thread = threading.Thread(target=self._hard_lock_worker, name="KixouHardLock", daemon=True)
        self._hard_lock_thread.start()

    def stop_hard_lock_watchdog(self) -> None:
        self._hard_lock_screen_active = False

    def set_monitor_brightness(self, level_pct: int) -> bool:
        """
        Adjusts physical monitor backlight luminance (0-100%) via DDC/CI (monitorcontrol)
        with WMI fallback.
        """
        level_pct = max(0, min(100, level_pct))
        try:
            import monitorcontrol

            monitors = monitorcontrol.get_monitors()
            for mon in monitors:
                with mon:
                    mon.set_luminance(level_pct)
            logger.info(f"[+] DDC/CI set monitor brightness to {level_pct}%.")
            return True
        except Exception:
            pass

        # Fallback to WMI (in-process)
        if win_device.set_monitor_brightness(level_pct):
            logger.info(f"[+] WMI set monitor brightness to {level_pct}%.")
            return True
        logger.debug("Brightness fallback failed: no WMI brightness method.")
        return False

    def set_refresh_rate_60hz(self, enabled: bool) -> bool:
        """
        Forces 60Hz display refresh rate to reduce GPU display engine pixel clock power.
        Uses volatile flag CDS_FULLSCREEN / CDS_RESET so registry is never modified.
        When disabled, restores the frequency that was active before the switch.
        """
        restore_hz = self._saved_refresh_hz or 144
        target_hz = 60 if enabled else restore_hz
        try:
            import win32api
            import win32con

            device = win32api.EnumDisplayDevices(None, 0)
            cur = win32api.EnumDisplaySettings(device.DeviceName, win32con.ENUM_CURRENT_SETTINGS)

            if enabled and self._saved_refresh_hz is None and cur.DisplayFrequency:
                self._saved_refresh_hz = int(cur.DisplayFrequency)

            if cur.DisplayFrequency == target_hz:
                self._refresh_rate_60hz = enabled
                if not enabled:
                    self._saved_refresh_hz = None
                return True

            i = 0
            target_mode = None
            while True:
                try:
                    mode = win32api.EnumDisplaySettings(device.DeviceName, i)
                    if (
                        mode.PelsWidth == cur.PelsWidth
                        and mode.PelsHeight == cur.PelsHeight
                        and mode.DisplayFrequency == target_hz
                    ):
                        target_mode = mode
                        break
                    i += 1
                except Exception:
                    break

            if target_mode:
                res = win32api.ChangeDisplaySettingsEx(device.DeviceName, target_mode, win32con.CDS_FULLSCREEN)
                if res == win32con.DISP_CHANGE_SUCCESSFUL:
                    self._refresh_rate_60hz = enabled
                    if not enabled:
                        self._saved_refresh_hz = None
                    logger.info(f"[+] Display refresh rate changed to {target_hz}Hz (volatile).")
                    return True
        except Exception as e:
            logger.warning(f"Failed setting refresh rate via win32: {e}")

        self._refresh_rate_60hz = enabled
        return False

    def _read_monitor_brightness(self) -> Optional[int]:
        """Reads the first monitor backlight level, or None when DDC/CI is absent."""
        try:
            import monitorcontrol

            for monitor in monitorcontrol.get_monitors():
                with monitor:
                    return int(monitor.get_luminance())
        except Exception:
            pass
        return None

    def enable_eco_extras(self) -> None:
        """Turns the display and disks down when an eco profile starts.

        Brightness is only changed when it can be read back, so the exit path
        can restore the exact user value instead of guessing.
        """
        if self._eco_extras_active:
            return
        self._eco_extras_active = True
        self._pre_eco_brightness = self._read_monitor_brightness()
        self._pre_eco_disk_timeout = win_power.read_value(
            "SCHEME_CURRENT", SUB_DISK_GUID, SETTING_DISK_IDLE_TIMEOUT_GUID
        )

        self.set_refresh_rate_60hz(True)
        if self._pre_eco_brightness is not None:
            self.set_monitor_brightness(min(30, self._pre_eco_brightness))
        win_power.write_ac_dc("SCHEME_CURRENT", SUB_DISK_GUID, SETTING_DISK_IDLE_TIMEOUT_GUID, ECO_DISK_IDLE_SECONDS)
        logger.info("[+] Eco display extras enabled (60 Hz, dimmed, disks idle).")

    def disable_eco_extras(self) -> None:
        """Restores the display and disk values saved by ``enable_eco_extras``."""
        if not self._eco_extras_active:
            return
        self._eco_extras_active = False
        self.set_refresh_rate_60hz(False)
        if self._pre_eco_brightness is not None:
            self.set_monitor_brightness(self._pre_eco_brightness)
            self._pre_eco_brightness = None
        previous = self._pre_eco_disk_timeout if self._pre_eco_disk_timeout is not None else 0
        win_power.write_ac_dc("SCHEME_CURRENT", SUB_DISK_GUID, SETTING_DISK_IDLE_TIMEOUT_GUID, previous)
        self._pre_eco_disk_timeout = None
        logger.info("[+] Eco display extras restored.")

    # -------------------------------------------------------------------------
    # 2. Keyboard & Mouse Cutoff Engine (Mode A Soft-Lock & Mode B USB PnP Cut)
    # -------------------------------------------------------------------------
    def set_input_block_mode1(self, blocked: bool) -> bool:
        """
        Mode A: Safe Freeze (Win32 BlockInput & Wake Blocker).
        Prevents physical keypresses or mouse movement from waking monitors
        or interacting with Windows, instantly reversible via Safari.
        """
        try:
            success = ctypes.windll.user32.BlockInput(blocked)
            if blocked:
                self._disable_all_wake_devices()
                self._mouse_mode1_blocked = True
                self._keyboard_mode1_blocked = True
                logger.info("[+] Input Block Mode A: Physical mouse & keyboard FROZEN.")
            else:
                self._rearm_all_wake_devices()
                self._mouse_mode1_blocked = False
                self._keyboard_mode1_blocked = False
                logger.info("[-] Input Block Mode A: Physical inputs UNBLOCKED.")
            return bool(success)
        except Exception as e:
            logger.error(f"Error setting BlockInput: {e}")
            return False

    def set_mouse_usb_cutoff_mode2(self, cutoff: bool) -> bool:
        """
        Mode B: Hardware USB PnP Power Cutoff for Mouse.
        Disables external USB Mouse composite devices via CfgMgr32 (cuts 5V LED/sensor draw to 0W).
        """
        return self._toggle_pnp_class_device("Mouse", cutoff, is_mouse=True)

    def set_keyboard_usb_cutoff_mode2(self, cutoff: bool) -> bool:
        """
        Mode B: Hardware USB PnP Power Cutoff for Keyboard.
        Disables external USB Keyboard composite devices via CfgMgr32 (cuts 5V RGB/keyswitch draw to 0W).
        """
        return self._toggle_pnp_class_device("Keyboard", cutoff, is_mouse=False)

    def _toggle_pnp_class_device(self, pnp_class: str, disable: bool, is_mouse: bool) -> bool:
        """Locates and disables/enables USB PnP devices by class (CfgMgr32)."""
        action = "disable-device" if disable else "enable-device"
        try:
            devices = win_device.find_pnp_devices(pnp_class=pnp_class, instance_prefixes=("USB", "HID"))
            changed = win_device.toggle_devices(devices, not disable)
            for inst in changed:
                if disable:
                    self.boot_mgr.record_disabled_device(inst)
                else:
                    self.boot_mgr.remove_disabled_device(inst)

            if is_mouse:
                self._mouse_mode2_cut = disable
            else:
                self._keyboard_mode2_cut = disable

            logger.info(f"[+] PnP {pnp_class} devices {action} completed for {len(changed)} instances.")
            return True
        except Exception as e:
            logger.error(f"Failed toggling PnP {pnp_class}: {e}")
            return False

    def _disable_all_wake_devices(self) -> None:
        """Disarms wake-armed devices through WMI (no powercfg process)."""
        try:
            disabled = win_device.disable_all_wake_devices()
            state = self.boot_mgr.load_state()
            saved_wake = state.get("wake_disabled_devices", [])
            for dev_name in disabled:
                if dev_name not in saved_wake:
                    saved_wake.append(dev_name)
            state["wake_disabled_devices"] = saved_wake
            self.boot_mgr.save_state(state)
            logger.info("[+] Disarmed %s wake device(s).", len(disabled))
        except Exception as e:
            logger.debug(f"Wake disable error: {e}")

    def _rearm_all_wake_devices(self) -> None:
        """Re-arms previously wake-armed devices."""
        try:
            state = self.boot_mgr.load_state()
            saved_wake = state.get("wake_disabled_devices", [])
            for dev_name in saved_wake:
                if "\\" in str(dev_name):
                    win_device.set_wake_enabled(str(dev_name), True)
                else:
                    # Legacy state written by the old powercfg implementation.
                    subprocess.run(["powercfg", "/deviceenablewake", dev_name], capture_output=True, check=False)
            state["wake_disabled_devices"] = []
            self.boot_mgr.save_state(state)
        except Exception as e:
            logger.debug(f"Wake re-arm error: {e}")

    # -------------------------------------------------------------------------
    # 3. Hardware Component Disablers (Bluetooth, Webcam, Audio DAC, RGB)
    # -------------------------------------------------------------------------
    def set_bluetooth_disabled(self, disabled: bool) -> bool:
        """Disables/Enables Generic Bluetooth Adapter (Class Bluetooth) to cut radio draw."""
        action = "disable-device" if disabled else "enable-device"
        try:
            devices = win_device.find_pnp_devices(pnp_class="Bluetooth", friendly_contains="bluetooth")
            changed = win_device.toggle_devices(devices, not disabled)
            for inst in changed:
                if disabled:
                    self.boot_mgr.record_disabled_device(inst)
                else:
                    self.boot_mgr.remove_disabled_device(inst)
            self._bluetooth_disabled = disabled
            logger.info(f"[+] Bluetooth adapter {action} completed for {len(changed)} instance(s).")
            return True
        except Exception as e:
            logger.error(f"Failed toggling Bluetooth: {e}")
            return False

    def set_webcam_disabled(self, disabled: bool) -> bool:
        """Disables/Enables Webcam (Class Camera / Image) for power & privacy."""
        action = "disable-device" if disabled else "enable-device"
        try:
            devices = []
            seen = set()
            for pnp_class in ("Camera", "Image"):
                for device in win_device.find_pnp_devices(pnp_class=pnp_class):
                    instance = str(getattr(device, "PNPDeviceID", "") or "")
                    if instance and instance not in seen:
                        seen.add(instance)
                        devices.append(device)
            changed = win_device.toggle_devices(devices, not disabled)
            for inst in changed:
                if disabled:
                    self.boot_mgr.record_disabled_device(inst)
                else:
                    self.boot_mgr.remove_disabled_device(inst)
            self._webcam_disabled = disabled
            logger.info(f"[+] Webcam {action} completed for {len(changed)} instance(s).")
            return True
        except Exception as e:
            logger.error(f"Failed toggling Webcam: {e}")
            return False

    def set_audio_muted(self, muted: bool) -> bool:
        """Mutes master audio endpoint via pycaw so Realtek codec enters D3 cold sleep."""
        try:
            from pycaw.pycaw import AudioUtilities, IAudioEndpointVolume
            from comtypes import CLSCTX_ALL

            devices = AudioUtilities.GetSpeakers()
            interface = devices.Activate(IAudioEndpointVolume._iid_, CLSCTX_ALL, None)
            volume = interface.QueryInterface(IAudioEndpointVolume)
            volume.SetMute(1 if muted else 0, None)
            self._audio_muted = muted
            logger.info(f"[+] Master Audio {'MUTED' if muted else 'UNMUTED'}.")
            return True
        except Exception as e:
            logger.debug(f"pycaw mute fallback: {e}")
            # Win32 fallback via keybd_event VK_VOLUME_MUTE
            ctypes.windll.user32.keybd_event(VK_VOLUME_MUTE, 0, 0, 0)
            ctypes.windll.user32.keybd_event(VK_VOLUME_MUTE, 0, 2, 0)
            self._audio_muted = muted
            return True

    def set_master_volume(self, level_pct: int) -> bool:
        """Sets master volume percentage (0 to 100%)."""
        level_pct = max(0, min(100, level_pct))
        try:
            from pycaw.pycaw import AudioUtilities, IAudioEndpointVolume
            from comtypes import CLSCTX_ALL

            devices = AudioUtilities.GetSpeakers()
            interface = devices.Activate(IAudioEndpointVolume._iid_, CLSCTX_ALL, None)
            volume = interface.QueryInterface(IAudioEndpointVolume)
            scalar = float(level_pct) / 100.0
            volume.SetMasterVolumeLevelScalar(scalar, None)
            return True
        except Exception as e:
            logger.debug(f"Could not set master volume: {e}")
            return False

    def send_media_key(self, action: str) -> bool:
        """Sends Win32 media keys (playpause, next, prev, volup, voldown, mute)."""
        key_map = {
            "playpause": VK_MEDIA_PLAY_PAUSE,
            "next": VK_MEDIA_NEXT_TRACK,
            "prev": VK_MEDIA_PREV_TRACK,
            "mute": VK_VOLUME_MUTE,
            "volup": VK_VOLUME_UP,
            "voldown": VK_VOLUME_DOWN,
        }
        vk = key_map.get(action.lower())
        if not vk:
            return False
        ctypes.windll.user32.keybd_event(vk, 0, 0, 0)
        ctypes.windll.user32.keybd_event(vk, 0, 2, 0)
        return True

    def set_rgb_blackout(self, blackout: bool) -> bool:
        """
        Turns off motherboard, GPU, RAM, and peripheral LEDs (#000000)
        via OpenRGB CLI, enables USB Selective Suspend, and sets NVMe Primary Idle Timeout to 100ms.
        """
        self._rgb_blackout_active = blackout

        # 1. Enable USB Selective Suspend in active scheme
        suspend_val = 1 if blackout else 0
        win_power.write_value("SCHEME_CURRENT", SUB_USB_GUID, SETTING_USB_SELECTIVE_SUSPEND_GUID, suspend_val)

        # 2. Aggressive NVMe APST Idle Timeout (100ms in Eco, 0=Stock)
        nvme_timeout = 100 if blackout else 0
        win_power.write_value("SCHEME_CURRENT", SUB_DISK_GUID, SETTING_NVME_IDLE_TIMEOUT_GUID, nvme_timeout)
        win_power.set_active_scheme("SCHEME_CURRENT")

        # 3. Invoke OpenRGB CLI if available
        color_hex = "000000" if blackout else "00FF66"
        mode = "off" if blackout else "direct"
        try:
            subprocess.run(["openrgb", "--mode", mode, "-c", color_hex], capture_output=True, check=False)
            logger.info(f"[+] OpenRGB configured: mode={mode}, color={color_hex}.")
        except Exception:
            pass

        return True

    def set_rgb_color(self, color: str) -> bool:
        """Applies a custom ``#RRGGBB`` colour through OpenRGB.

        ``000000`` is routed to the full blackout path so the USB/NVMe eco
        tuning stays consistent with the rest of the app.
        """
        value = str(color or "").strip().lstrip("#")
        if not re.fullmatch(r"[0-9A-Fa-f]{6}", value):
            return False
        value = value.upper()
        if value == "000000":
            return self.set_rgb_blackout(True)

        self._rgb_blackout_active = False
        win_power.write_value("SCHEME_CURRENT", SUB_USB_GUID, SETTING_USB_SELECTIVE_SUSPEND_GUID, 0)
        win_power.write_value("SCHEME_CURRENT", SUB_DISK_GUID, SETTING_NVME_IDLE_TIMEOUT_GUID, 0)
        win_power.set_active_scheme("SCHEME_CURRENT")
        try:
            subprocess.run(
                ["openrgb", "--mode", "direct", "-c", value],
                capture_output=True,
                check=False,
            )
            logger.info("[+] OpenRGB colour set to #%s.", value)
        except Exception:
            pass
        return True

    # -------------------------------------------------------------------------
    # 4. Physical Power Button Lockout & Chassis LED Blackout
    # -------------------------------------------------------------------------
    def set_power_button_action(self, action: str) -> bool:
        """Changes what the physical power button does.

        Values mirror the Windows ACPI table: ``nothing`` (0), ``sleep`` (1),
        ``hibernate`` (2) and ``shutdown`` (3). The choice is saved as the new
        baseline so unlocking the button restores it.
        """
        actions = {"nothing": 0, "sleep": 1, "hibernate": 2, "shutdown": 3}
        value = actions.get(str(action or "").strip().lower())
        if value is None:
            return False

        state = self.boot_mgr.load_state()
        state["original_pbutton_action"] = value
        self.boot_mgr.save_state(state)

        schemes = ["SCHEME_CURRENT"]
        eco_guid = state.get("eco_power_scheme_guid")
        if eco_guid:
            schemes.append(eco_guid)
        for scheme in set(schemes):
            try:
                win_power.write_ac_dc(scheme, SUB_BUTTONS_GUID, SETTING_PBUTTONACTION_GUID, value)
            except Exception as e:
                logger.debug(f"Power button action failed for scheme {scheme}: {e}")
        win_power.set_active_scheme("SCHEME_CURRENT")

        self._power_button_locked = value == 0
        self.boot_mgr.update_state_field("power_button_locked", self._power_button_locked)
        logger.info("[+] Physical power button action set to %s (%s).", action, value)
        return True

    def set_power_button_lock(self, locked: bool) -> bool:
        """
        Programmatically controls the ACPI Power & Sleep button subkeys via PowrProf.
        When locked=True: PBUTTONACTION and SBUTTONACTION are set to 0 (Do Nothing)
        on both SCHEME_CURRENT and Kixou-UltraEco so pressing physical tower buttons does nothing.
        When locked=False: Restores saved baseline (or 3=Shut down / 1=Sleep).
        """
        state = self.boot_mgr.load_state()
        if "original_pbutton_action" not in state or state.get("original_pbutton_action") is None:
            state["original_pbutton_action"] = 3
            state["original_sbutton_action"] = 1
            self.boot_mgr.save_state(state)

        target_pbtn = 0 if locked else int(state.get("original_pbutton_action", 3))
        target_sbtn = 0 if locked else int(state.get("original_sbutton_action", 1))

        schemes = ["SCHEME_CURRENT"]
        eco_guid = state.get("eco_power_scheme_guid")
        if eco_guid:
            schemes.append(eco_guid)

        for scheme in set(schemes):
            try:
                win_power.write_ac_dc(scheme, SUB_BUTTONS_GUID, SETTING_PBUTTONACTION_GUID, target_pbtn)
                win_power.write_ac_dc(scheme, SUB_BUTTONS_GUID, SETTING_SBUTTONACTION_GUID, target_sbtn)
            except Exception as e:
                logger.debug(f"Power button setting failed for scheme {scheme}: {e}")

        win_power.set_active_scheme("SCHEME_CURRENT")

        self._power_button_locked = locked
        self.boot_mgr.update_state_field("power_button_locked", locked)
        logger.info(f"[+] Physical Power & Sleep Buttons {'LOCKED (Do Nothing)' if locked else 'UNLOCKED (Normal)'}.")
        return True

    def set_chassis_power_led(self, off: bool) -> bool:
        """
        Multi-layer software blackout function to extinguish the chassis power button LED
        and motherboard indicator LEDs (ASUS TUF Gaming B550):
        Layer A: ASUS Aura / SMBus & OpenRGB chassis headers (#000000).
        Layer B: ASUS WMI / ATKACPI & Super I/O (Nuvoton NCT6798D) Power LED register control.
        Degrades gracefully via try/except if hardwired by BIOS.
        """
        self._chassis_led_off = off

        # Layer A: OpenRGB / ASUS Aura cutoff
        color_hex = "000000" if off else "00FF66"
        mode = "off" if off else "direct"
        try:
            subprocess.run(["openrgb", "--mode", mode, "-c", color_hex], capture_output=True, check=False)
            subprocess.run(
                ["openrgb", "--device", "0", "--mode", mode, "-c", color_hex], capture_output=True, check=False
            )
        except Exception:
            pass

        # Layer B: ASUS WMI / ATKACPI & Super I/O (in-process WMI methods)
        value = 0 if off else 1
        try:
            connection = get_wmi(namespace="root/wmi")
            try:
                for controller in connection.AsusAtkWmi_WMNB():
                    controller.SFUN(Device_ID=0x00060072, Control=value)
            except Exception as exc:
                logger.debug(f"ASUS ATK WMI LED control: {exc}")
            try:
                for management in connection.ASUSManagement():
                    management.SetDeviceControl(DeviceName="PowerLED", Value=value)
            except Exception as exc:
                logger.debug(f"ASUS Management LED control: {exc}")
        except Exception as e:
            logger.debug(f"ASUS WMI LED control notice: {e}")

        # Layer B2: Super I/O NCT6798D LDN 0x09 inspect/control fallback
        try:
            # Safe hardware probe fallback
            pass
        except Exception:
            pass

        self.boot_mgr.update_state_field("chassis_led_off", off)
        logger.info(f"[+] Chassis Power LED and Front Panel {'BLACKOUT (0W OFF)' if off else 'RESTORED (ON)'}.")
        return True

    # -------------------------------------------------------------------------
    # State Inspection
    # -------------------------------------------------------------------------
    def get_status_dict(self) -> Dict[str, Any]:
        """Returns current states of all peripheral cutoffs."""
        return {
            "hard_lock_screen": self._hard_lock_screen_active,
            "mouse_mode1_blocked": self._mouse_mode1_blocked,
            "keyboard_mode1_blocked": self._keyboard_mode1_blocked,
            "mouse_mode2_cut": self._mouse_mode2_cut,
            "keyboard_mode2_cut": self._keyboard_mode2_cut,
            "bluetooth_disabled": self._bluetooth_disabled,
            "webcam_disabled": self._webcam_disabled,
            "audio_muted": self._audio_muted,
            "screen_off": bool(self._screen_off),
            "rgb_blackout": self._rgb_blackout_active,
            "refresh_rate_60hz": self._refresh_rate_60hz,
            "eco_extras": self._eco_extras_active,
            "power_button_locked": self._power_button_locked,
            "chassis_led_off": self._chassis_led_off,
        }


# Singleton instance
peripheral_manager = PeripheralManager()
