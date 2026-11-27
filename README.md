# ⚡ KIXOU CONTROL CENTER
### Extreme Windows 11 Power-Throttling Engine, Wi-Fi 6 Hotspot Manager & iOS Safari Remote PWA

Designed and optimized specifically for **Kixou**:
- **CPU**: AMD Ryzen 9 5900X (Zen 3 Vermeer, 12C/24T, 2x CCDs)
- **GPU**: NVIDIA GeForce RTX 4060 Ti (8 GB GDDR6, AD106)
- **NIC WAN**: Realtek Gaming 2.5GbE Family Controller
- **Soft-AP Hotspot**: MediaTek Wi-Fi 6 MT7921 (`PCI\VEN_14C3&DEV_7961`)
- **OS**: Windows 11 64-bit (Elevated Admin, Public network profile)

---

## 🚀 Key Architectural Capabilities

1. **Unthrottled Wi-Fi 6 Network Island & Bbox SSID Spoofer (`core/network_fortress.py`)**:
   - WinRT API integration (`NetworkOperatorTetheringManager` & `NetworkOperatorTetheringAccessPointConfiguration`).
   - 1-Tap authentic Bouygues Telecom Bbox SSID generator (`Bbox-XXXXXXXX`, 8 uppercase hex characters).
   - Frequency band toggle (`5 GHz` for max iPhone throughput or `2.4 GHz` for range).
   - Realtek EEE & Green Ethernet disabled; Wi-Fi 6 TransmitPower locked to 100%.
   - Keep-alive registry patch (`PeerlessTimeoutEnabled = 0`) & 5-second automatic recovery watchdog.
   - Secondary NIC shedding toggle (VMware VMnet1, VMnet8, USB2.0 Ethernet).

2. **Ryzen 9 5900X Silicon Core Parking & Quarantine (`core/cpu_optimizer.py`)**:
   - Clones isolated `Kixou-UltraEco` power scheme without touching stock presets.
   - PBO/Core Performance Boost completely disabled (`PERFBOOSTMODE = 0`) -> Vcore drops to ~0.85V.
   - Frequency capped at 1800 MHz (Ultra-Eco) / 2600 MHz (Light-Eco).
   - Core Parking: 22 out of 24 logical threads parked into deep hardware C6 sleep (`CPMAXCORES = 8%`).
   - Process quarantine: Pins non-network background tasks to Core 0 (Bitmask `0x03`) at `IDLE_PRIORITY_CLASS`. Entire CCD1 (threads 12–23) power-gated.

3. **NVIDIA RTX 4060 Ti Deep P8 Lockdown (`core/gpu_optimizer.py`)**:
   - Clamps board power limit to minimum floor (~50W).
   - Locks Core Clock to 210 MHz and VRAM Clock to 405 MHz (`nvidia-smi -lgc 210,210` & `-lmc 405,405`).
   - PCIe ASPM Link State Power Management forced to Maximum Power Savings (L1 Substates).
   - 1-Tap instant restoration back to full stock gaming clocks.

4. **Hardware Peripheral & Display Cutoff Engine (`core/peripheral_manager.py`)**:
   - Instant Screen Off (`WM_SYSCOMMAND, SC_MONITORPOWER, 2`) with `ES_CONTINUOUS | ES_SYSTEM_REQUIRED` keeping Hotspot awake.
   - **Hard-Lock Monitors Off**: Persistent blackout suppressing mouse/keyboard wake events until unlocked from iPhone.
   - DDC/CI Hardware Luminance Slider (0–100%) via `monitorcontrol`.
   - Volatile 60Hz display refresh rate switch (`ChangeDisplaySettingsEx`).
   - Mouse & Keyboard Cutoff: Mode A (Win32 BlockInput) & Mode B (USB PnP hardware disable cutting 5V sensor draw to 0W).
   - Device Manager Cutoffs: Bluetooth radio, Webcam (`Appareils photo`), Audio DAC Mute / D3 sleep, Full RGB blackout (`#000000`).
   - Media Remote: Volume slider, Mute, Play/Pause, Next/Previous track.

5. **Smart Boot & Reboot Orchestrator (`core/boot_manager.py`)**:
   - 100% Reboot Reversibility (`STOCK_RESTORE` failsafe by default).
   - Mode 1: Pure Stock Reset on reboot.
   - Mode 2: **Headless Ultra-Eco Server Mode**: Boots directly into Ultra-Eco, activates Mobile Hotspot and FastAPI server before user login (`AtStartup` as `NT AUTHORITY\SYSTEM`), screens off.
   - Mode 3: **Stock + Hotspot Mode**: Boots at full gaming speed with Hotspot and Safari server auto-started.

6. **Full-Stack iOS Safari Dark Mode PWA (`ui/web_dashboard.py` + `ui/templates/index.html`)**:
   - Runs on `http://192.168.137.1:8080` and `http://kixou.local:8080`.
   - 5 Bottom Tabs: Conso (Telemetry), Modes (Cutoffs), Hotspot (Bbox), Boot (Reboot), Tâches (Task Manager).
   - Live 60s WebSocket charts, 24-Thread Ryzen Grid, hero cards.
   - Adaptive polling: 1.0s when active, automatically throttles to 15.0s when idle and monitor off (<0.1% CPU overhead).

7. **Terminal UI (`ui/tui_dashboard.py`)**:
   - Sleek console interface with live metrics and an ASCII QR code ready to be scanned with the iPhone camera.

---

## 🛠️ Quick Start

### 1. Automated Installation
Run PowerShell as Administrator:
```powershell
.\install_setup.ps1
```

### 2. Launch Kixou Control Center
Double-click `Kixou Control Center.lnk` on the Desktop or run:
```powershell
python main.py
```
*(Or for background headless service: `python main.py --headless`)*

### 3. Connect from iPhone Safari
1. Connect your iPhone to the Wi-Fi hotspot (e.g. `Bbox-2C63E0D4`).
2. Scan the ASCII QR code in the terminal or open Safari to:
   - **`http://192.168.137.1:8080`**
   - **`http://kixou.local:8080`**
3. Tap the Share button in Safari -> **"Add to Home Screen"** for full-screen native iOS PWA experience!

---

## 🦺 Emergency Recovery
If you ever want an instant hard reset of all hardware back to 100% stock:
- Double-click **`emergency_restore.bat`**
- Or run in PowerShell: `.\boot_rollback.ps1`
