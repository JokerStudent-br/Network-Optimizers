# Network Optimizers

This package contains three standalone programs:

- `otimizador_fedora.sh` — Fedora and compatible distributions using NetworkManager.
- `otimizador_debian.sh` — Debian and compatible distributions using NetworkManager.
- `otimizador_windows.bat` — Windows 10/11 using built-in PowerShell and `netsh`.

## Menu

- **0 — Standard Optimization:** measures network performance and applies only the conservative adjustment described below, when applicable.
- **1 — Advanced Optimization:** runs the standard mode and adds route diagnostics. On Linux, it may offer to install `mtr` (free software) and requests authorization before installation.
- **2 — Restore:** attempts to restore the exact value saved before the modification.
- **3 — Exit.**

## What Is Changed

### Fedora / Debian

If an active Wi-Fi connection managed by NetworkManager is detected, the program saves the original value of `802-11-wireless.powersave` and sets it to `2` (Wi-Fi power saving disabled) only for the currently connected Wi-Fi profile.

It attempts to reapply the property without forcing a disconnection.

This change may help reduce occasional delays related to power-saving mode on some wireless adapters, but it does not guarantee lower ping.

On Ethernet connections or systems without NetworkManager, the program only collects diagnostic information.

The advanced mode may install `mtr` (`mtr` on Fedora; `mtr-tiny` on Debian). The program explains the package's purpose and requests authorization before using the package manager.

`mtr` measures the network route; it does not accelerate the connection.

### Windows

The program checks the TCP Receive Window Auto-Tuning Level for the Internet profile.

Only if the current value is `Disabled`, `HighlyRestricted`, or `Restricted`, the program saves the original value and uses `netsh` to change it to `normal`.

This may improve TCP throughput behavior in certain scenarios, but it does not directly reduce UDP latency, which is commonly used by online games.

The advanced mode uses `tracert`, which is already included in Windows. No additional tools are installed.

## How to Run

### Fedora

1. Copy `otimizador_fedora.sh` to a folder.
2. Open a Terminal in that folder.
3. Run:

   ```bash
   chmod +x otimizador_fedora.sh
   ./otimizador_fedora.sh
   ```

   The program will request your administrative password through `sudo` when necessary.

### Debian

1. Copy `otimizador_debian.sh` to a folder.
2. Open a Terminal in that folder.
3. Run:

   ```bash
   chmod +x otimizador_debian.sh
   ./otimizador_debian.sh
   ```

   The program will request your administrative password through `sudo` when necessary.

### Windows

1. Right-click `otimizador_windows.bat`.
2. Select **Run as administrator** (or approve the elevation prompt when it appears).
3. Select an option from the menu.

The `.bat` file contains an embedded PowerShell section and temporarily extracts it to `%TEMP%` for execution. The temporary file is removed when execution finishes.

## Restoration and Backups

- Linux: `/var/lib/pcf-network-optimizer/backup.env`
- Windows: `%ProgramData%\PCFacilitadoNetworkOptimizer\backup.json`

The program does not overwrite a pending backup.

If a previous optimization has not yet been restored, select **2 — Restore** first.

The backup is only deleted after a successful restoration.

Reports are saved in the `NetworkOptimizer-Reports` folder inside the user's home directory.

These reports may contain network interface names, private IP addresses, gateway information, and route hops. Review their contents before publishing or sharing them.

## Important Limitations

- The ping test to `1.1.1.1` is only an external reference.
- You can enter the IP address or domain of the server at the beginning of the test. However, the server may block ICMP traffic or prioritize its responses differently from the game's UDP traffic.
- ISP routing, physical distance to the server, congestion, Wi-Fi conditions, router performance, and other devices' network activity may have a greater impact on results.
- The program does not modify your router or ISP configuration.
- The following settings are not modified: DNS, MTU, IPv6, firewall, antivirus, VPN, security services, offloads, or experimental TCP parameters.
- The scripts have been checked for Bash syntax and file structure, but have not been executed on real Fedora, Debian, or Windows machines during this session. Review the source code before execution and keep a backup of your files.
