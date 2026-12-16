<div align="center">
  <div style="display: flex; align-items: center; justify-content: center; gap: 12px;">
    <img src="assets/images/icon.png" width="64" alt="API-WOL Logo"/>
    <h1>API-WOL</h1>
  </div>
  <p><b>Remote Wake-on-LAN &amp; Shutdown API. Wake, monitor, and power off machines across your local network safely via Tailscale or LAN.</b></p>

  <!-- Badges -->
  <a href="https://go.dev/"><img src="https://img.shields.io/badge/Go-%2300ADD8.svg?style=flat&logo=go&logoColor=white" alt="Go"></a>
  <a href="https://gin-gonic.com/"><img src="https://img.shields.io/badge/Gin-%23008ECF.svg?style=flat&logo=gin&logoColor=white" alt="Gin"></a>
  <a href="https://tailscale.com/"><img src="https://img.shields.io/badge/Tailscale-%23374151.svg?style=flat&logo=tailscale&logoColor=white" alt="Tailscale"></a>
  <a href="https://github.com/VOID575/API-WOL/releases"><img src="https://img.shields.io/github/v/release/VOID575/API-WOL?style=flat&logo=github&label=Release&color=green" alt="Release"></a>
</div>

---

A lightweight and fast REST API written in **Go** (using the [Gin](https://github.com/gin-gonic/gin) framework) designed to manage and inspect the power state of remote machines from an API host gateway:
1. **Remote Wake-up (Wake-on-LAN)** via UDP Magic Packets broadcasted over the local area network.
2. **Clean Remote Shutdown** securely executed over **SSH** (OpenSSH over your Tailscale VPN or LAN) for both **Linux** and **Windows** hosts.
3. **Gateway Health & Machine Reachability Status** via `GET /status` and `GET /status/:ip` (supporting both Tailscale CGNAT and local network targets).

---

## Table of Contents

- [Architecture & How It Works](#architecture--how-it-works)
- [Prerequisites](#prerequisites)
- [Automated Setup (`install/`)](#automated-setup-install)
  - [First Install (Gateway + Target Machines)](#first-install-gateway--target-machines)
  - [Link Additional Target Machines](#link-additional-target-machines)
- [How to Use the `install/` Scripts Properly](#how-to-use-the-install-scripts-properly)
  - [Where to Run the Scripts & Prerequisites](#where-to-run-the-scripts--prerequisites)
  - [Step 1 — Initialize the API Gateway (`first_install.sh`)](#step-1--initialize-the-api-gateway-first_installsh)
  - [Step 2 — Link Target Linux Machines (`link.sh`)](#step-2--link-target-linux-machines-linksh)
  - [Choosing Between `[0] Existing User` and `[1] Create a New User`](#choosing-between-0-existing-user-and-1-create-a-new-user)
  - [Re-running & Idempotency Notes](#re-running--idempotency-notes)
- [Manual Target Configuration](#manual-target-configuration)
  - [Linux Targets (OpenSSH & Shutdown Permissions)](#linux-targets-openssh--shutdown-permissions)
  - [Windows Targets](#windows-targets)
- [Installation & Quick Start](#installation--quick-start)
  - [Build and Run](#build-and-run)
  - [Running on Android (Termux)](#running-on-android-termux)
  - [Network Binding Configuration (`API_WOL_ADDR`)](#network-binding-configuration-api_wol_addr)
  - [Deployment with `systemd` (Linux)](#deployment-with-systemd-linux)
- [API Reference](#api-reference)
  - [1. Wake a Machine (`POST /wakeonlan`)](#1-wake-a-machine-post-wakeonlan)
  - [2. Shut Down a Machine (`POST /shutdown`)](#2-shut-down-a-machine-post-shutdown)
  - [3. API Health Check (`GET /status`)](#3-api-health-check-get-status)
  - [4. Check Machine Status (`GET /status/:ip`)](#4-check-machine-status-get-statusip)
- [Project Structure](#project-structure)
- [Troubleshooting & FAQ](#-troubleshooting--faq)

---

## Architecture & How It Works

```
                                      +---------------------------------------------+
                                      |            Local Area Network (LAN)         |
                                      |                                             |
                         [Magic Packet]     +--------------------------------+      |
                     +--------------------> | Target Machine (Sleeping/Off)  |      |
                     |   (UDP Broadcast)    | MAC: AA:BB:CC:DD:EE:FF         |      |
                     |                      +--------------------------------+      |
+-------------+      |                                                              |
| HTTP Client | ---> | [ API-WOL (Go / Gin) ]                                       |
+-------------+      | (API Host Gateway — Linux / Termux)                          |
                     |                                                              |
                     +--------------------------------------------------------------+
                     |                Tailscale VPN / Local Network                 |
                     |                                                              |
                     | [ssh (key auth) /    +--------------------------------+      |
                     |  ping probes] -----> | Target Machine (Powered on)    |      |
                                            | IP: 100.x.y.z or LAN IP        |      |
                                            +--------------------------------+      |
                                      +---------------------------------------------+
```

### How Does It Work?
- **Wake-on-LAN (`POST /wakeonlan`)**: The API builds a magic packet consisting of 6 `0xFF` bytes followed by 16 repetitions of the target MAC address, and broadcasts it over UDP to the specified network subnet using `github.com/mdlayher/wol` (defaulting to UDP port `:9` if no port is specified). The API host gateway must be physically or logically connected to the same local network (broadcast domain) as the target machine.
- **Shutdown (`POST /shutdown`)**: The API executes a remote command using the standard OpenSSH client (`ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes <user>@<ip> <command>`). Depending on the specified target OS:
  - **Linux**: `sudo shutdown -h now`
  - **Windows**: `shutdown /s /t 0 /f`
  The API explicitly handles SSH exit code `255` (which occurs when the target machine cuts the SSH connection abruptly during immediate shutdown) and treats it as a successful completion.
  > [!NOTE]
  > **Why standard `ssh` instead of `tailscale ssh`?**
  > Using the standard OpenSSH client with SSH key authentication (`~/.ssh/id_ed25519`) works across all gateway environments — including **Termux on Android** running the Tailscale Android app (where the `tailscale` CLI binary is not exposed in `$PATH`), as well as Linux, macOS, and Windows. Tailscale simply acts as the encrypted VPN tunnel, with no Tailscale Tags, ACL SSH rules, or `--ssh` flags needed.
- **Status (`GET /status` & `GET /status/:ip`)**: `GET /status` reports whether the API host gateway service is responsive. `GET /status/:ip` validates the target IP address and probes reachability from the API host gateway within a 2.5-second timeout (`2500ms`): Tailscale CGNAT IPs (`100.64.0.0/10`) are probed concurrently with `tailscale ping --c=1 --timeout=2s` and `ping -c 1 -W 1` (naturally relying on `ping` when the `tailscale` CLI is absent, such as on Termux), while other IPs are probed with `ping -c 1 -W 1`.

---

## Prerequisites

1. **API Host Gateway** (Linux server, Raspberry Pi, or Android phone with **Termux**):
   - [Go](https://go.dev/) 1.22+ (`go.mod` specifies `go 1.26.5`).
   - OpenSSH client (`ssh`, `ssh-keygen`, `ssh-copy-id`).
   - Connected to your Tailscale network (via the Tailscale Linux daemon or the Tailscale Android app) and to the local Wi-Fi/Ethernet subnet of the target machines for Wake-on-LAN.
2. **Target Machines**:
   - **For Wake-on-LAN**: Motherboard and Network Interface Card (NIC) with Wake-on-LAN enabled in BIOS/UEFI and OS power management settings.
   - **For Shutdown**: OpenSSH server (`sshd`) running and reachable from the gateway over Tailscale or LAN, with the gateway's SSH public key authorized and passwordless shutdown permissions configured.

---

## Automated Setup (`install/`)

Interactive helper scripts are provided in [`install/`](install/) to set up both the API gateway (Termux or Linux) and your remote Linux target machines in one workflow:

```bash
bash install/install.sh
```

### First Install (Gateway + Target Machines)

Choose **`[0] First install`** (or run `bash install/first_install.sh` directly) when setting up the API gateway for the first time:
1. Checks and installs missing gateway prerequisites (`openssh` and `golang` automatically on **Termux**; `openssh-client` via `apt`/`dnf`/`pacman` on Linux).
2. Builds the `api-wol` binary (`go build -o api-wol cmd/api/main.go`) if Go is available.
3. Generates an Ed25519 SSH key pair (`~/.ssh/id_ed25519`) if one does not already exist.
4. Offers to immediately link one or more target Linux machines via `install/link.sh`.

### Link Additional Target Machines

Choose **`[1] Link a target machine`** (or run `bash install/link.sh` directly) whenever you want to add a new Linux target machine to an existing gateway:
1. Ensures `~/.ssh/id_ed25519` exists (without overwriting existing keys).
2. Prompts for the target IP (e.g. Tailscale `100.x.y.z` or LAN IP) or hostname.
3. Lets you choose an **existing user** or **create a new user** on the remote machine.
4. Copies the gateway's SSH public key to the target user (`ssh-copy-id`, or directly into `~/.ssh/authorized_keys` when creating a new user).
5. Connects to the target machine over SSH (`ssh -t`) and configures `/etc/sudoers.d/tailscale-shutdown` (`NOPASSWD: /sbin/shutdown, /usr/sbin/shutdown`), validating syntax with `visudo -cf` before installing with `0440` permissions.
6. Verifies passwordless SSH connectivity (`BatchMode=yes`) and lets you loop to add more machines.

---

## How to Use the `install/` Scripts Properly

### Where to Run the Scripts & Prerequisites

All scripts in [`install/`](install/) are meant to be executed **on the API host gateway** (your Linux server, Raspberry Pi, or Android device running Termux), **not** on the target machines you want to shut down.

Before running `bash install/install.sh`:
1. **On the Gateway**:
   - Connect the gateway to your **Tailscale** network (or ensure it is on the same LAN as your target machines).
   - On Linux, make sure your user has `sudo` privileges (or run as `root`) if `openssh-client` needs to be installed.
   - Note that on standard Linux distributions, `first_install.sh` installs `openssh-client` automatically, but **does not install Go** for you (unlike Termux, which installs both `openssh` and `golang` via `pkg`). If you want `first_install.sh` to compile `./api-wol` immediately, install Go `1.22+` beforehand.
2. **On each Target Linux Machine** (before linking it):
   - **OpenSSH Server (`sshd`)** must be installed, running, and reachable on port `22` from the gateway (`sudo apt install -y openssh-server && sudo systemctl enable --now ssh` on Debian/Ubuntu).
   - **`sudo`** must be installed on the target machine (`link.sh` aborts if `sudo` is missing).
   - You must know the credentials of an account on the target machine that has `sudo` or `root` privileges so `link.sh` can write `/etc/sudoers.d/tailscale-shutdown`.
   - *(Note: `install/link.sh` is for **Linux targets only**. For Windows targets, follow the [Windows Targets](#windows-targets) manual steps.)*

### Step 1 — Initialize the API Gateway (`first_install.sh`)

From the root of the repository on your gateway, launch the interactive menu:

```bash
cd API-WOL
bash install/install.sh
```

Select **`[0]`** (or run `bash install/first_install.sh` directly):
- The script detects automatically whether it is running on **Termux** or **Linux** (`apt`, `dnf`, or `pacman`).
- It installs missing dependencies, compiles `./api-wol` if `go` is present, and generates `~/.ssh/id_ed25519` (without a passphrase so the API can run unattended).
- At the end, it asks:
  ```text
  Do you want to link a target Linux machine now? [Y/n]:
  ```
  Press **Enter** (or `y`) to immediately chain into `install/link.sh`, or `n` if you want to link machines later.

### Step 2 — Link Target Linux Machines (`link.sh`)

Whenever you want to add a new Linux target machine (or re-verify an existing one), run:

```bash
bash install/install.sh   # then choose [1]
# or directly:
bash install/link.sh
```

Follow the prompts for each machine:
1. **Target IP or hostname**: Enter the Tailscale IP (`100.x.y.z`), MagicDNS name, or local LAN IP of the machine you want to shut down.
2. **User mode (`[0]` or `[1]`)**: Choose whether to use an existing Linux account or create a dedicated one (see below).
3. **SSH & sudo authentication**: Enter the target account's password when `ssh-copy-id` or `ssh -t` prompts you for it (this is a one-time setup).
4. **Automatic verification**: At the end of the process, `link.sh` runs a non-interactive test (`BatchMode=yes ... whoami`). You should see:
   ```text
   Success! Connected as '<target_user>' on <machine> with shutdown permissions configured.
   ```
5. **Link additional machines**: Answer `y` at `Do you want to link another machine? [y/N]:` to configure your next Linux host in the same session, or press **Enter** to exit.

> [!TIP]
> The `<target_user>` and `<machine>` values you configured here are the exact `"user"` and `"ip"` fields you should send later in your `POST /shutdown` JSON requests.

### Choosing Between `[0] Existing User` and `[1] Create a New User`

| Option | When to Use | What `link.sh` Asks & Does |
| :--- | :--- | :--- |
| **`[0]` Existing user** *(default)* | You already have a user account on the target machine (e.g. `valentin`) and want API-WOL to SSH into it. | Prompts for the existing `target_user`, then asks for an `ssh_user` with `sudo`/`root` privileges (press **Enter** to reuse `target_user`). Runs `ssh-copy-id` if passwordless SSH isn't working yet, then installs `/etc/sudoers.d/tailscale-shutdown`. |
| **`[1]` Create a new user** | You want a dedicated account (e.g. `apiwol`) separate from your personal login user. | Prompts for an existing `ssh_user` with `sudo`/`root` privileges, then the new `target_user` name (lowercase Linux username). Creates the user remotely (`adduser` or `useradd` + `passwd`), installs `~/.ssh/id_ed25519.pub` into its `authorized_keys`, and configures `/etc/sudoers.d/tailscale-shutdown`. |

### Re-running & Idempotency Notes

- **Existing SSH keys are preserved**: Neither `first_install.sh` nor `link.sh` overwrites `~/.ssh/id_ed25519` if it already exists.
- **No duplicate `authorized_keys` entries**: When creating/configuring a user in mode `[1]`, the script checks with `grep -qF` before appending your public key.
- **Sudoers file overwrite behavior**: `link.sh` writes `/etc/sudoers.d/tailscale-shutdown` using `install`, meaning it replaces any previous `/etc/sudoers.d/tailscale-shutdown` file on that target machine. If you link **multiple users on the same target machine**, note that only the last linked user will remain in `/etc/sudoers.d/tailscale-shutdown`.

---

## Manual Target Configuration

If you prefer configuring target machines manually instead of using `install/install.sh`:

### Linux Targets (OpenSSH & Shutdown Permissions)

1. **Install and enable OpenSSH Server (and `sudo`)** on the target Debian/Ubuntu machine:
   ```bash
   sudo apt update && sudo apt install -y openssh-server sudo
   sudo systemctl enable --now ssh
   ```
2. **Authorize the gateway's SSH public key** from the gateway:
   ```bash
   ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519   # Skip if already generated
   ssh-copy-id -i ~/.ssh/id_ed25519.pub <user>@<target-ip>
   ```
3. **Allow `shutdown` without a password prompt** on the target Linux machine (replace `valentin` with your username):
   ```bash
   echo "valentin ALL=(ALL) NOPASSWD: /sbin/shutdown, /usr/sbin/shutdown" | sudo tee /etc/sudoers.d/tailscale-shutdown
   sudo chmod 0440 /etc/sudoers.d/tailscale-shutdown
   sudo visudo -cf /etc/sudoers.d/tailscale-shutdown
   ```
   > [!IMPORTANT]
   > Always validate sudoers drop-in files with `sudo visudo -cf`. Invalid syntax in `/etc/sudoers.d/` will prevent `sudo` from working on the target host.

### Windows Targets

The command executed is `shutdown /s /t 0 /f`.
- Enable **OpenSSH Server** on Windows (`Optional Features` / `Add-WindowsCapability`).
- Add the gateway's SSH public key (`~/.ssh/id_ed25519.pub`) to `C:\ProgramData\ssh\administrators_authorized_keys` (for Administrator accounts, with permissions restricted to `SYSTEM` and `Administrators`) or `%USERPROFILE%\.ssh\authorized_keys`.
- The user specified in the API payload must belong to the local **Administrators** group or have the `SeShutdownPrivilege` policy assigned.

---

## Installation & Quick Start

### Build and Run

1. **Clone the repository**:
   ```bash
   git clone <repo-url>
   cd API-WOL
   ```

2. **Option A — Automated setup (recommended)**:
   ```bash
   bash install/install.sh
   ```

3. **Option B — Manual build & run**:
   ```bash
   go mod download
   go build -o api-wol cmd/api/main.go
   ./api-wol
   ```
   Or in development mode:
   ```bash
   go run cmd/api/main.go
   ```

### Running on Android (Termux)

1. Install **Tailscale** from Google Play / F-Droid and connect your phone to your tailnet.
2. Open **Termux**, clone the repository, and run the installer:
   ```bash
   pkg update && pkg install -y git
   git clone <repo-url>
   cd API-WOL
   bash install/install.sh
   ```
   Choose **`[0] First install`** to automatically install `openssh` and `golang`, compile `./api-wol`, generate your SSH key, and configure your target Linux machines over SSH.
3. Start the API:
   ```bash
   GIN_MODE=release ./api-wol
   ```
   *(Tip: use `termux-wake-lock` in Termux so Android does not suspend the process in the background.)*

### Network Binding Configuration (`API_WOL_ADDR`)

By default, `cmd/api/main.go` binds to `0.0.0.0:8080`, making the API gateway accessible from other devices on your Tailnet and local network.

You can override the bind address via the `API_WOL_ADDR` environment variable (for example, to bind specifically to your gateway's Tailscale IP address or restrict access to loopback):
```bash
API_WOL_ADDR=100.x.y.z:8080 ./api-wol
```

---

### Deployment with `systemd` (Linux)

To run the API as a background daemon that automatically starts on system boot on a Linux gateway:

1. Create a service file `/etc/systemd/system/api-wol.service`:
   ```ini
   [Unit]
   Description=API-WOL Service
   After=network.target tailscaled.service
   Wants=tailscaled.service

   [Service]
   Type=simple
   User=valentin
   WorkingDirectory=/home/valentin/linux_extension/API-WOL
   ExecStart=/home/valentin/linux_extension/API-WOL/api-wol
   Restart=always
   RestartSec=5
   Environment=GIN_MODE=release
   # Environment=API_WOL_ADDR=0.0.0.0:8080

   [Install]
   WantedBy=multi-user.target
   ```

2. Reload `systemd` and enable the service:
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl enable --now api-wol.service
   sudo systemctl status api-wol.service
   ```

---

## API Reference

### 1. Wake a Machine (`POST /wakeonlan`)

Broadcasts a Wake-on-LAN Magic Packet to wake up a sleeping or powered-off machine.

- **Method**: `POST`
- **Path**: `/wakeonlan`
- **Headers**: `Content-Type: application/json`

#### Request Body Parameters (JSON)

| Field | Type | Required | Description | Example |
| :--- | :--- | :---: | :--- | :--- |
| `broadcast_address` | String | Yes | Subnet broadcast IP address (optional UDP port; defaults to `:9` if omitted) | `"192.168.1.255"` or `"192.168.1.255:9"` |
| `mac_address` | String | Yes | Target machine MAC address (separated by `:` or `-`) | `"AA:BB:CC:DD:EE:FF"` |

> [!NOTE]
> The UDP port in `broadcast_address` is optional: if omitted (e.g. `"192.168.1.255"` or `"255.255.255.255"`), the API automatically appends `:9` (default Wake-on-LAN port). Explicit ports (e.g. `"192.168.1.255:9"` or `"192.168.1.255:7"`) are preserved. If your network uses a `255.255.255.0` netmask on `192.168.1.0/24`, the broadcast address is `192.168.1.255`. For global broadcast (if supported by your physical network router), use `255.255.255.255`.

#### cURL Example

```bash
curl -X POST http://localhost:8080/wakeonlan \
  -H "Content-Type: application/json" \
  -d '{
    "broadcast_address": "192.168.1.255",
    "mac_address": "00:11:22:33:44:55"
  }'
```

#### PowerShell Example

```powershell
$body = @{
    broadcast_address = "192.168.1.255:9"
    mac_address = "00:11:22:33:44:55"
} | ConvertTo-Json

Invoke-RestMethod -Uri "http://localhost:8080/wakeonlan" -Method POST -ContentType "application/json" -Body $body
```

#### Responses

- **`200 OK`**: Magic packet successfully sent.
  ```json
  {
    "message": "Magic packet sent successfully",
    "target": "00:11:22:33:44:55"
  }
  ```
- **`400 Bad Request`**: Missing required fields, invalid MAC address, or malformed JSON payload.
  ```json
  {
    "message": "Invalid request body"
  }
  ```
- **`500 Internal Server Error`**: Socket initialization error or network failure.
  ```json
  {
    "message": "Error initializing the network socket"
  }
  ```

---

### 2. Shut Down a Machine (`POST /shutdown`)

Executes a remote power-off command on a target host over SSH (`BatchMode=yes`).

- **Method**: `POST`
- **Path**: `/shutdown`
- **Headers**: `Content-Type: application/json`

#### Request Body Parameters (JSON)

| Field | Type | Required | Description | Examples |
| :--- | :--- | :---: | :--- | :--- |
| `ip` | String | Yes | Target Tailscale IP (`100.x.y.z`), MagicDNS hostname, or LAN IP | `"100.85.120.45"` or `"my-pc.tailnet-xyz.ts.net"` |
| `port` | String | No | Optional SSH port (kept for client compatibility; standard SSH port `22` is used) | `"22"` |
| `user` | String | Yes | Remote target user account name | `"valentin"`, `"root"`, `"admin"` |
| `os` | String | Yes | Target operating system (`"linux"` or `"windows"`) | `"linux"`, `"windows"` |

#### cURL Example (Linux Target)

```bash
curl -X POST http://localhost:8080/shutdown \
  -H "Content-Type: application/json" \
  -d '{
    "ip": "100.85.120.45",
    "user": "valentin",
    "os": "linux"
  }'
```

#### cURL Example (Windows Target)

```bash
curl -X POST http://localhost:8080/shutdown \
  -H "Content-Type: application/json" \
  -d '{
    "ip": "100.85.120.90",
    "port": "22",
    "user": "Administrator",
    "os": "windows"
  }'
```

#### Responses

- **`200 OK`**: Shutdown signal successfully sent.
  ```json
  {
    "message": "Signal d'extinction transmis avec succès vers 100.85.120.45"
  }
  ```
- **`400 Bad Request`**: Missing required fields or malformed JSON payload.
  ```json
  {
    "message": "Corps de requête invalide"
  }
  ```
- **`500 Internal Server Error`**: Execution failure when calling SSH.
  ```json
  {
    "message": "Échec de l'exécution: Erreur SSH (Exit Code): exit status 1"
  }
  ```

---

### 3. API Health Check (`GET /status`)

Checks whether the API-WOL service running on the API host gateway is reachable and healthy.

- **Method**: `GET`
- **Path**: `/status`

#### cURL Example

```bash
curl http://localhost:8080/status
```

#### Responses

- **`200 OK`**: Service is healthy.
  ```json
  {
    "status": "ok"
  }
  ```

---

### 4. Check Machine Status (`GET /status/:ip`)

Checks whether a target machine is reachable from the API host gateway within a 2.5-second (`2500ms`) timeout:
- **Tailscale CGNAT IPs (`100.64.0.0/10`)**: Concurrently runs `tailscale ping --c=1 --timeout=2s <ip>` and `ping -c 1 -W 1 <ip>`, returning `"online"` as soon as either probe succeeds.
- **Other IPv4/IPv6 IPs**: Runs `ping -c 1 -W 1 <ip>`.

- **Method**: `GET`
- **Path**: `/status/:ip`

#### Path Parameters

| Parameter | Type | Required | Description | Examples |
| :--- | :--- | :---: | :--- | :--- |
| `ip` | String | Yes | Valid IPv4 or IPv6 target address | `"100.85.120.45"`, `"192.168.1.50"` |

#### cURL Example

```bash
curl http://localhost:8080/status/100.85.120.45
```

#### Responses

- **`200 OK`** (reachable):
  ```json
  {
    "status": "online"
  }
  ```
- **`200 OK`** (unreachable or timed out):
  ```json
  {
    "status": "offline"
  }
  ```
- **`400 Bad Request`** (invalid IP address):
  ```json
  {
    "error": "Invalid IP address"
  }
  ```

---

## Project Structure

```
API-WOL/
├── assets/
│   └── images/
│       └── icon.png                # Project logo displayed in README
├── cmd/
│   └── api/
│       └── main.go                 # Entry point, API_WOL_ADDR config, Gin router setup & HTTP server
├── install/
│   ├── install.sh                  # Interactive installer menu (First install / Link a machine)
│   ├── first_install.sh            # Gateway setup (OpenSSH, Go build, SSH key) + chains to link.sh
│   └── link.sh                     # Link target Linux hosts (SSH key copy, user & sudoers setup, verification)
├── internal/
│   ├── system/
│   │   ├── commands.go             # SSH shutdown & machine reachability probe logic
│   │   ├── constants.go            # Linux and Windows shutdown command strings
│   │   ├── handler.go              # HTTP handlers for POST /shutdown, GET /status & GET /status/:ip
│   │   └── http_payload.go         # ShutdownPayload struct definition
│   └── wol/
│       ├── handler.go              # HTTP handler for POST /wakeonlan
│       ├── http_payload.go         # WolPayload struct definition
│       └── sender.go               # UDP Magic Packet sender & broadcast address normalization
├── go.mod                          # Go module dependencies
├── go.sum                          # Module checksums
└── README.md                       # Project documentation
```

---

## Troubleshooting & FAQ

### 1. The target machine doesn't wake up after calling `/wakeonlan`
- **BIOS/UEFI Configuration**: Verify that *Wake on LAN* (or *Power On By PCI-E Device*) is enabled in the BIOS/UEFI settings.
- **Windows Power Settings**: Disable *Fast Startup* in Windows Control Panel. Fast Startup puts network adapters into an ultra-low power hibernation state where they might not listen for Magic Packets.
- **Broadcast Subnet**: The API host gateway and the target device must share the same local broadcast domain. Physical network routers discard directed UDP broadcast packets crossing subnets unless explicitly configured.
- **Address Format**: `broadcast_address` accepts an IP with or without a port (e.g. `192.168.1.255` automatically defaults to port `:9`, or you can pass `192.168.1.255:9` / `192.168.1.255:7`).

### 2. Shutdown fails with an SSH error
- **Passwordless SSH Connectivity**: From the API host gateway terminal (or Termux), verify key authentication works without prompts:
  ```bash
  ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes <user>@<ip> whoami
  ```
  If this asks for a password or fails with `Permission denied`, run `bash install/link.sh` (or `ssh-copy-id -i ~/.ssh/id_ed25519.pub <user>@<ip>`).
- **Host Key Changed (Target Reinstalled)**: If you reinstall a target machine while reusing the same Tailscale or LAN IP, `StrictHostKeyChecking=accept-new` will refuse the changed host key. Remove the old entry on the gateway:
  ```bash
  ssh-keygen -R <ip>
  ```
- **Password Prompt (Linux `sudo`)**: If `sudo shutdown` requests a password, ensure the `NOPASSWD` rule is configured in `/etc/sudoers.d/tailscale-shutdown` (automatically handled by `bash install/link.sh`) and validated with `sudo visudo -cf /etc/sudoers.d/tailscale-shutdown`.
- **Network / Tailscale Reachability**: Ensure both the gateway and the target machine are connected to Tailscale (or the same LAN) and that the target's `sshd` is listening on port `22`.

### 3. API is unreachable from other Tailnet devices
By default, the server binds to `0.0.0.0:8080` across all network interfaces (including Tailscale). If it is unreachable:
- Ensure `API_WOL_ADDR` is not overridden to `localhost:8080` or another loopback-only address.
- Verify that the API host gateway's firewall allows inbound TCP traffic on port `8080` (or your configured port).
- Check your Tailscale ACL policy to confirm clients are permitted to reach the API host gateway.
