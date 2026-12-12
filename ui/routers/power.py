"""Power profiles, scenes, display, peripherals, media, night mode and limits."""

from __future__ import annotations

import asyncio
from typing import Any, Dict

from fastapi.responses import JSONResponse

from core.automation_engine import automation_engine
from core.boot_profile import VALID_PROFILES as BOOT_PROFILES
from core.boot_profile import load as load_boot_profile
from core.boot_profile import save as save_boot_profile
from core.cpu_optimizer import (
    PROFILE_LIGHT_ECO,
    PROFILE_STOCK,
    PROFILE_SUPREME_ECO,
    PROFILE_ULTRA_ECO,
    cpu_optimizer,
)
from core.gpu_optimizer import gpu_optimizer
from core.hardware_limits import hardware_limits
from core.network_fortress import network_fortress
from core.night_scheduler import night_scheduler
from core.peripheral_manager import peripheral_manager
from core.power_profiles import apply_profile_now
from core.qos_limiter import qos_limiter
from core.scenes import scene_store
from core.thermal_watchdog import thermal_watchdog
from core.wake_profile import VALID_PROFILES as WAKE_PROFILES
from core.wake_profile import clear as clear_wake_profile
from core.wake_profile import load as load_wake_profile
from core.wake_profile import save as save_wake_profile
from ui.routers.deps import _night_status, app, cache, cached_call, hub, queue_hardware_action
from ui.routers.models import (
    AutomationRulesRequest,
    BootProfileRequest,
    BrightnessRequest,
    CpuLimitRequest,
    GpuLimitRequest,
    MediaKeyRequest,
    NightConfigRequest,
    PowerButtonActionRequest,
    ProfileRequest,
    RgbColorRequest,
    SceneCaptureRequest,
    SceneReorderRequest,
    SceneRequest,
    ToggleRequest,
    VolumeRequest,
    WakeProfileRequest,
    WatchdogConfigRequest,
)


# -----------------------------------------------------------------------------
# Master power profiles
# -----------------------------------------------------------------------------
@app.post("/api/profile")
@app.post("/api/power/profile")
async def set_power_profile(req: ProfileRequest):
    profile = req.profile.upper()
    if profile not in (PROFILE_SUPREME_ECO, PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK):
        return JSONResponse(status_code=400, content={"error": f"Invalid profile: {req.profile}"})

    cpu_optimizer.current_profile = profile
    queue_hardware_action(apply_profile_now, profile, source="dashboard")
    # An explicit profile switch supersedes a pending remote-wake request.
    await asyncio.to_thread(clear_wake_profile)
    return {"status": "ok", "profile": profile, "queued": True}


@app.get("/api/system/boot-profile")
async def get_boot_profile_endpoint():
    """Profile applied at every Windows boot (persisted on disk)."""
    data = await asyncio.to_thread(load_boot_profile)
    return {"status": "ok", "profile": data["profile"], "options": list(BOOT_PROFILES)}


@app.post("/api/system/boot-profile")
async def set_boot_profile_endpoint(req: BootProfileRequest):
    data = await asyncio.to_thread(save_boot_profile, req.profile)
    if data is None:
        return JSONResponse(status_code=400, content={"error": f"Invalid profile: {req.profile}"})
    return {"status": "ok", "profile": data["profile"], "options": list(BOOT_PROFILES)}


@app.get("/api/system/wake-profile")
async def get_wake_profile_endpoint():
    """Profile applied after the next remote wake-up (persisted on disk)."""
    data = await asyncio.to_thread(load_wake_profile)
    return {"status": "ok", "profile": data["profile"], "options": list(WAKE_PROFILES)}


@app.post("/api/system/wake-profile")
async def set_wake_profile_endpoint(req: WakeProfileRequest):
    data = await asyncio.to_thread(save_wake_profile, req.profile)
    if data is None:
        return JSONResponse(status_code=400, content={"error": f"Invalid profile: {req.profile}"})
    return {"status": "ok", "profile": data["profile"], "options": list(WAKE_PROFILES)}


# -----------------------------------------------------------------------------
# One-tap scenes
# -----------------------------------------------------------------------------
def _capture_scene_actions() -> Dict[str, Any]:
    """Snapshot the current hardware state into scene actions."""
    status = peripheral_manager.get_status_dict()
    return {
        "profile": cpu_optimizer.current_profile,
        "night_mode": bool(night_scheduler.is_night_mode_active),
        "screen_on": not bool(getattr(peripheral_manager, "_screen_off", False)),
        "rgb_blackout": bool(status.get("rgb_blackout")),
        "chassis_led_off": bool(status.get("chassis_led_off")),
        "power_button_lock": bool(status.get("power_button_locked")),
        "audio_mute": bool(status.get("audio_muted")),
        "bluetooth_off": bool(status.get("bluetooth_disabled")),
        "webcam_off": bool(status.get("webcam_disabled")),
        "qos_cap": qos_limiter.current_cap_preset,
        "qos_vip": bool(qos_limiter.qos_enabled),
        "pause_updates": bool(qos_limiter.windows_update_paused),
    }


def _apply_scene_now(scene: Dict[str, Any]) -> None:
    """Runs a scene on the hardware worker thread.

    Order matters: night mode is applied first (it rewrites many peripherals),
    then the explicit profile, then every field the scene actually overrides.
    """
    actions = scene.get("actions") or {}

    night = actions.get("night_mode")
    if night is True and not night_scheduler.is_night_mode_active:
        night_scheduler.activate_night_mode(manual=True)
    elif night is False and night_scheduler.is_night_mode_active:
        night_scheduler.exit_night_mode(manual=True)

    profile = actions.get("profile")
    if profile:
        cpu_optimizer.current_profile = profile
        apply_profile_now(profile)

    if "screen_on" in actions:
        screen_on = bool(actions["screen_on"])
        peripheral_manager._screen_off = not screen_on
        if screen_on:
            peripheral_manager.turn_on_monitors()
        else:
            peripheral_manager.turn_off_monitors()

    if "brightness" in actions:
        peripheral_manager.set_monitor_brightness(int(actions["brightness"]))
    if "volume" in actions:
        peripheral_manager.set_master_volume(int(actions["volume"]))

    peripheral_setters = (
        ("rgb_blackout", peripheral_manager.set_rgb_blackout),
        ("chassis_led_off", peripheral_manager.set_chassis_power_led),
        ("power_button_lock", peripheral_manager.set_power_button_lock),
        ("audio_mute", peripheral_manager.set_audio_muted),
        ("bluetooth_off", peripheral_manager.set_bluetooth_disabled),
        ("webcam_off", peripheral_manager.set_webcam_disabled),
    )
    for key, setter in peripheral_setters:
        if key in actions:
            setter(bool(actions[key]))

    cap = actions.get("qos_cap")
    if cap:
        qos_limiter.current_cap_preset = cap
        qos_limiter.set_background_throttle_cap(cap)
    if "qos_vip" in actions:
        qos_limiter.qos_enabled = bool(actions["qos_vip"])
        qos_limiter.set_qos_hotspot_priority(qos_limiter.qos_enabled)
    if "pause_updates" in actions:
        qos_limiter.windows_update_paused = bool(actions["pause_updates"])
        qos_limiter.set_pause_windows_updates(qos_limiter.windows_update_paused)


@app.get("/api/scenes")
async def get_scenes():
    return {"scenes": await asyncio.to_thread(scene_store.list)}


@app.get("/api/scenes/current")
async def get_current_scene_actions():
    """Snapshot of the live hardware state, shaped like scene actions."""
    return {"actions": await asyncio.to_thread(_capture_scene_actions)}


@app.post("/api/scenes")
async def save_scene(req: SceneRequest):
    payload = req.model_dump(exclude_none=True)
    try:
        scene = await asyncio.to_thread(scene_store.upsert, payload, req.id)
    except ValueError as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    return {
        "status": "ok",
        "scene": scene,
        "scenes": await asyncio.to_thread(scene_store.list),
    }


@app.post("/api/scenes/capture")
async def capture_scene(req: SceneCaptureRequest):
    payload = {
        "name": req.name,
        "icon": req.icon,
        "color": req.color,
        "actions": _capture_scene_actions(),
    }
    try:
        scene = await asyncio.to_thread(scene_store.upsert, payload, None)
    except ValueError as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    return {
        "status": "ok",
        "scene": scene,
        "scenes": await asyncio.to_thread(scene_store.list),
    }


@app.delete("/api/scenes/{scene_id}")
async def delete_scene(scene_id: str):
    removed = await asyncio.to_thread(scene_store.delete, scene_id)
    if not removed:
        return JSONResponse(status_code=404, content={"error": "Scène inconnue."})
    return {"status": "ok", "scenes": await asyncio.to_thread(scene_store.list)}


@app.post("/api/scenes/reorder")
async def reorder_scenes(req: SceneReorderRequest):
    scenes = await asyncio.to_thread(scene_store.reorder, req.ids)
    return {"status": "ok", "scenes": scenes}


@app.post("/api/scenes/{scene_id}/apply")
async def apply_scene(scene_id: str):
    scene = await asyncio.to_thread(scene_store.get, scene_id)
    if scene is None:
        return JSONResponse(status_code=404, content={"error": "Scène inconnue."})
    queue_hardware_action(_apply_scene_now, scene)
    return {"status": "ok", "queued": True, "scene": scene}


# -----------------------------------------------------------------------------
# Display controls
# -----------------------------------------------------------------------------
@app.post("/api/display/power")
async def toggle_display_power(data: dict):
    state = str(data.get("state", "on")).lower()
    if state == "off":
        peripheral_manager._screen_off = True
        queue_hardware_action(peripheral_manager.turn_off_monitors)
    else:
        peripheral_manager._screen_off = False
        queue_hardware_action(peripheral_manager.turn_on_monitors)
    return {"status": "ok", "state": state, "queued": True}


@app.post("/api/display/screen-off")
async def turn_off_screen():
    peripheral_manager._screen_off = True
    queue_hardware_action(peripheral_manager.turn_off_monitors)
    return {"status": "ok", "queued": True}


@app.post("/api/display/screen-on")
async def turn_on_screen():
    peripheral_manager._screen_off = False
    queue_hardware_action(peripheral_manager.turn_on_monitors)
    return {"status": "ok", "queued": True}


@app.post("/api/display/hard-lock")
@app.post("/api/display/hardlock")
async def set_hard_lock_screen(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._hard_lock_screen_active = enabled
    hub._sync_engine()
    queue_hardware_action(peripheral_manager.set_hard_lock_screen, enabled)
    return {"status": "ok", "hard_lock": enabled, "queued": True}


@app.post("/api/display/brightness")
async def set_brightness(req: BrightnessRequest):
    level = max(0, min(100, req.level))
    queue_hardware_action(peripheral_manager.set_monitor_brightness, level)
    return {"status": "ok", "brightness": level, "queued": True}


@app.post("/api/display/refresh-rate")
async def toggle_refresh_rate(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._refresh_rate_60hz = enabled
    queue_hardware_action(peripheral_manager.set_refresh_rate_60hz, enabled)
    return {"status": "ok", "60hz": enabled, "queued": True}


# -----------------------------------------------------------------------------
# Peripheral cutoffs
# -----------------------------------------------------------------------------
@app.post("/api/peripherals/mouse-block")
@app.post("/api/peripherals/mouse_m1")
async def toggle_mouse_block(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._mouse_blocked_mode1 = enabled
    queue_hardware_action(peripheral_manager.set_input_block_mode1, enabled)
    return {"status": "ok", "blocked": enabled, "queued": True}


@app.post("/api/peripherals/keyboard-block")
@app.post("/api/peripherals/keyboard_m1")
async def toggle_keyboard_block(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._keyboard_blocked_mode1 = enabled
    queue_hardware_action(peripheral_manager.set_input_block_mode1, enabled)
    return {"status": "ok", "blocked": enabled, "queued": True}


@app.post("/api/peripherals/mouse-cutoff")
@app.post("/api/peripherals/mouse_m2")
async def toggle_mouse_usb_cutoff(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._mouse_mode2_cut = enabled
    queue_hardware_action(peripheral_manager.set_mouse_usb_cutoff_mode2, enabled)
    return {"status": "ok", "cut": enabled, "queued": True}


@app.post("/api/peripherals/keyboard-cutoff")
@app.post("/api/peripherals/keyboard_m2")
async def toggle_keyboard_usb_cutoff(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._keyboard_mode2_cut = enabled
    queue_hardware_action(peripheral_manager.set_keyboard_usb_cutoff_mode2, enabled)
    return {"status": "ok", "cut": enabled, "queued": True}


@app.post("/api/peripherals/bluetooth")
async def toggle_bluetooth(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._bluetooth_disabled = enabled
    queue_hardware_action(peripheral_manager.set_bluetooth_disabled, enabled)
    return {"status": "ok", "disabled": enabled, "queued": True}


@app.post("/api/peripherals/webcam")
async def toggle_webcam(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._webcam_disabled = enabled
    queue_hardware_action(peripheral_manager.set_webcam_disabled, enabled)
    return {"status": "ok", "disabled": enabled, "queued": True}


@app.post("/api/peripherals/audio-mute")
@app.post("/api/peripherals/audio")
async def toggle_audio(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._audio_muted = enabled
    queue_hardware_action(peripheral_manager.set_audio_muted, enabled)
    return {"status": "ok", "muted": enabled, "queued": True}


@app.post("/api/peripherals/secondary-nics")
async def toggle_secondary_nics(req: ToggleRequest):
    enabled = req.is_enabled
    network_fortress._secondary_nics_disabled = enabled
    queue_hardware_action(network_fortress.set_secondary_nics_disabled, enabled)
    return {"status": "ok", "disabled": enabled, "queued": True}


@app.post("/api/peripherals/rgb-blackout")
@app.post("/api/peripherals/rgb")
async def toggle_rgb_blackout(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._rgb_blackout_active = enabled
    queue_hardware_action(peripheral_manager.set_rgb_blackout, enabled)
    return {"status": "ok", "blackout": enabled, "queued": True}


@app.post("/api/peripherals/rgb-color")
async def set_rgb_color(req: RgbColorRequest):
    applied = await asyncio.to_thread(peripheral_manager.set_rgb_color, req.color)
    if not applied:
        return JSONResponse(status_code=400, content={"error": "Couleur RGB invalide (#RRGGBB)"})
    return {"status": "ok", "color": req.color.lstrip("#").upper(), "queued": True}


@app.post("/api/peripherals/power-button-lock")
@app.post("/api/peripherals/power-button")
async def toggle_power_button_lock(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._power_button_locked = enabled
    queue_hardware_action(peripheral_manager.set_power_button_lock, enabled)
    return {"status": "ok", "power_button_locked": enabled, "queued": True}


@app.post("/api/peripherals/power-button-action")
async def set_power_button_action(req: PowerButtonActionRequest):
    applied = await asyncio.to_thread(peripheral_manager.set_power_button_action, req.action)
    if not applied:
        return JSONResponse(status_code=400, content={"error": "Action de bouton invalide"})
    return {"status": "ok", "power_button_action": req.action.lower()}


@app.post("/api/peripherals/chassis-led")
@app.post("/api/peripherals/power-led")
async def toggle_chassis_led(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._chassis_led_off = enabled
    queue_hardware_action(peripheral_manager.set_chassis_power_led, enabled)
    return {"status": "ok", "chassis_led_off": enabled, "queued": True}


# -----------------------------------------------------------------------------
# Media & volume
# -----------------------------------------------------------------------------
@app.post("/api/media/volume")
async def set_volume(req: VolumeRequest):
    level = max(0, min(100, req.level))
    queue_hardware_action(peripheral_manager.set_master_volume, level)
    return {"status": "ok", "level": level, "queued": True}


@app.post("/api/media/key")
async def send_media_command(req: MediaKeyRequest):
    action = req.action.strip().lower()
    queue_hardware_action(peripheral_manager.send_media_key, action)
    return {"status": "ok", "action": action, "queued": True}


# -----------------------------------------------------------------------------
# Thermal Watchdog
# -----------------------------------------------------------------------------
@app.get("/api/watchdog/status")
async def get_watchdog_status():
    return await asyncio.to_thread(thermal_watchdog.get_status)


@app.post("/api/watchdog/config")
@app.post("/api/watchdog/thresholds")
async def update_watchdog_config(req: WatchdogConfigRequest):
    updates = {k: v for k, v in req.model_dump().items() if v is not None}
    if updates:
        await asyncio.to_thread(thermal_watchdog.save_config, updates)
    return {"status": "ok", "config": thermal_watchdog.config}


@app.post("/api/watchdog/cancel-shutdown")
async def cancel_watchdog_shutdown():
    await asyncio.to_thread(thermal_watchdog.cancel_emergency_shutdown)
    return {"status": "ok", "shutdown_cancelled": True}


@app.post("/api/watchdog/clear-log")
@app.post("/api/watchdog/clear_events")
async def clear_watchdog_log():
    await asyncio.to_thread(thermal_watchdog.clear_events)
    return {"status": "ok"}


# -----------------------------------------------------------------------------
# Silent Night Mode
# -----------------------------------------------------------------------------
@app.get("/api/night/status")
async def get_night_status():
    return await asyncio.to_thread(_night_status)


@app.post("/api/night/toggle")
async def toggle_night_mode(req: ToggleRequest):
    enabled = req.is_enabled
    night_scheduler.is_night_mode_active = enabled
    if enabled:
        queue_hardware_action(night_scheduler.activate_night_mode, manual=True)
    else:
        queue_hardware_action(night_scheduler.exit_night_mode, manual=True)
    return {"status": "ok", "night_mode": enabled, "queued": True}


@app.post("/api/night/config")
@app.post("/api/night/schedule")
async def update_night_config(req: NightConfigRequest):
    data = req.model_dump(exclude_none=True)
    if "enabled" in data:
        data["schedule_enabled"] = data.pop("enabled")
    await asyncio.to_thread(night_scheduler.update_config, data)
    return {"status": "ok", "config": night_scheduler.config}


# -----------------------------------------------------------------------------
# Automation rules
# -----------------------------------------------------------------------------
@app.get("/api/automation/rules")
async def get_automation_rules():
    return JSONResponse(content=automation_engine.get_rules(), headers={"Cache-Control": "no-store"})


@app.post("/api/automation/rules")
async def update_automation_rules(req: AutomationRulesRequest):
    updates = {key: value for key, value in req.model_dump(exclude_none=True).items()}
    rules = automation_engine.update_rules(updates)
    await hub.push_now()
    return rules


# -----------------------------------------------------------------------------
# Fine-grained hardware limits
# -----------------------------------------------------------------------------
@app.get("/api/limits")
async def get_hardware_limits():
    status = await cached_call("limits.status", 3.0, hardware_limits.get_status)
    return JSONResponse(content=status, headers={"Cache-Control": "no-store"})


@app.post("/api/limits/gpu")
async def set_gpu_limit(req: GpuLimitRequest):
    result = await asyncio.to_thread(hardware_limits.set_gpu_power_limit, req.watts)
    cache.drop("limits.status")
    await hub.push_now()
    return result


@app.post("/api/limits/cpu")
async def set_cpu_limit(req: CpuLimitRequest):
    result: Dict[str, Any] = {}
    if req.max_percent is not None:
        result["cpu"] = await asyncio.to_thread(hardware_limits.set_cpu_max_percent, req.max_percent)
    if req.boost is not None:
        result["boost"] = await asyncio.to_thread(hardware_limits.set_cpu_boost, req.boost)
    cache.drop("limits.status")
    await hub.push_now()
    return result or {"status": "noop"}


@app.post("/api/limits/reset")
async def reset_hardware_limits():
    result = await asyncio.to_thread(hardware_limits.reset_limits)
    cache.drop("limits.status")
    await hub.push_now()
    return result
