"""Pydantic request models shared by the dashboard routers."""

from __future__ import annotations

from typing import Any, Dict, List, Optional

from pydantic import BaseModel


class AuthLoginRequest(BaseModel):
    token: str


class ProfileRequest(BaseModel):
    profile: str  # SUPREME_ECO, ULTRA_ECO, LIGHT_ECO, STOCK_GAMING


class BrightnessRequest(BaseModel):
    level: int  # 0 to 100


class VolumeRequest(BaseModel):
    level: int  # 0 to 100


class MediaKeyRequest(BaseModel):
    action: str  # playpause, next, prev, volup, voldown, mute


class ToggleRequest(BaseModel):
    enabled: Optional[bool] = None
    enable: Optional[bool] = None

    @property
    def is_enabled(self) -> bool:
        if self.enabled is not None:
            return self.enabled
        if self.enable is not None:
            return self.enable
        return True


class RgbColorRequest(BaseModel):
    color: str  # #RRGGBB


class PowerButtonActionRequest(BaseModel):
    action: str  # nothing, sleep, hibernate, shutdown


class HotspotConfigRequest(BaseModel):
    ssid: str
    passphrase: Optional[str] = None
    band: Optional[str] = "5ghz"  # 5ghz, 2.4ghz, auto


class RebootRequest(BaseModel):
    mode: str  # STOCK_RESTORE, HEADLESS_ECO_HOTSPOT, STOCK_HOTSPOT


class ShutdownRequest(BaseModel):
    timer_seconds: int = 0


class KillProcessRequest(BaseModel):
    pid: int


class ClipboardRequest(BaseModel):
    text: str


class WatchdogConfigRequest(BaseModel):
    enabled: Optional[bool] = None
    warn_cpu_c: Optional[float] = None
    warn_gpu_c: Optional[float] = None
    crit_cpu_c: Optional[float] = None
    crit_gpu_c: Optional[float] = None
    shutdown_cpu_c: Optional[float] = None
    shutdown_gpu_c: Optional[float] = None
    shutdown_grace_sec: Optional[int] = None
    restore_profile: Optional[bool] = None
    restore_delay_sec: Optional[float] = None
    restore_cpu_c: Optional[float] = None
    restore_gpu_c: Optional[float] = None
    auto_kill_runaway: Optional[bool] = None


class NetworkModeRequest(BaseModel):
    mode: str = "LAN_HOTSPOT"
    force: bool = False


class NetworkCategoryRequest(BaseModel):
    category: str = "Private"


class NightConfigRequest(BaseModel):
    schedule_enabled: Optional[bool] = None
    enabled: Optional[bool] = None
    start_time: Optional[str] = None
    end_time: Optional[str] = None
    restore_mode: Optional[str] = None
    days: Optional[List[int]] = None
    skip_when_active: Optional[bool] = None
    active_grace_minutes: Optional[float] = None


class ScreenClickRequest(BaseModel):
    x_pct: float
    y_pct: float
    button: str = "left"
    double: bool = False
    monitor_idx: int = 1


class ScreenKeyRequest(BaseModel):
    action: Optional[str] = None
    key: Optional[str] = None


class ScreenTextRequest(BaseModel):
    text: str


class CustomAppRequest(BaseModel):
    name: str
    launch_path: str
    icon: Optional[str] = "terminal"


class TerminalExecRequest(BaseModel):
    command: str
    shell_type: Optional[str] = "powershell"


class LeanRunRequest(BaseModel):
    code: str
    timeout_sec: Optional[int] = None


class TweakApplyRequest(BaseModel):
    id: str
    value: Any


class TweakIdRequest(BaseModel):
    id: str


class TweakServiceRequest(BaseModel):
    action: str  # start, stop


class TweakCacheCleanRequest(BaseModel):
    targets: Optional[List[str]] = None


class TweakDisplayRequest(BaseModel):
    width: int
    height: int
    refresh: Optional[int] = None


class WifiTrustRequest(BaseModel):
    mac: str
    name: Optional[str] = None


class WifiBlockRequest(BaseModel):
    mac: str
    ip: Optional[str] = ""


class QosThrottleRequest(BaseModel):
    preset: Optional[str] = None
    profile: Optional[str] = None


class OpenFileRequest(BaseModel):
    filename: str


class ShareFileRequest(BaseModel):
    filename: str
    ttl_seconds: int = 600


class RenameFileRequest(BaseModel):
    filename: str
    new_name: str


class GpuLimitRequest(BaseModel):
    watts: float


class CpuLimitRequest(BaseModel):
    max_percent: Optional[float] = None
    boost: Optional[bool] = None


class EnergyConfigRequest(BaseModel):
    tariff_eur_kwh: float
    co2_g_per_kwh: Optional[float] = None


class PowerMeterRequest(BaseModel):
    enabled: Optional[bool] = None
    driver: Optional[str] = None  # tasmota, shelly
    host: Optional[str] = None
    username: Optional[str] = None
    password: Optional[str] = None


class PowerTargetRequest(BaseModel):
    enabled: Optional[bool] = None
    target_watts: Optional[float] = None
    hysteresis_watts: Optional[float] = None


class ScreenMoveRequest(BaseModel):
    dx: float
    dy: float


class ScreenScrollRequest(BaseModel):
    amount: float


class ScreenButtonRequest(BaseModel):
    button: str = "left"
    action: str = "click"  # click, down, up


class DisplayModeRequest(BaseModel):
    mode: str  # extend, clone, internal, external


class WakeProfileRequest(BaseModel):
    profile: str


class BootProfileRequest(BaseModel):
    profile: str


class SceneRequest(BaseModel):
    id: Optional[str] = None
    name: str
    icon: Optional[str] = None
    color: Optional[str] = None
    actions: Optional[Dict[str, Any]] = None


class SceneReorderRequest(BaseModel):
    ids: List[str] = []


class SceneCaptureRequest(BaseModel):
    name: str
    icon: Optional[str] = None
    color: Optional[str] = None


class AutomationRulesRequest(BaseModel):
    enabled: Optional[bool] = None
    return_wake: Optional[bool] = None
    idle: Optional[Dict[str, Any]] = None
    empty_hotspot: Optional[Dict[str, Any]] = None


class AlertsConfigRequest(BaseModel):
    enabled: Optional[bool] = None
    telegram_token: Optional[str] = None
    telegram_chat: Optional[str] = None
    discord_webhook: Optional[str] = None
    ntfy_topic: Optional[str] = None
    ntfy_server: Optional[str] = None
    events: Optional[Dict[str, bool]] = None


class PushSubscribeRequest(BaseModel):
    subscription: Dict[str, Any]


class PushUnsubscribeRequest(BaseModel):
    endpoint: str


class ApnsRegisterRequest(BaseModel):
    token: str
    environment: Optional[str] = None
    platform: Optional[str] = "ios"


class ApnsUnregisterRequest(BaseModel):
    token: str
