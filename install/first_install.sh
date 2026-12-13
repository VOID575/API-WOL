#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

is_termux() {
    [ -n "${TERMUX_VERSION:-}" ] || [ -d /data/data/com.termux/files/usr ]
}

install_gateway_deps() {
    local need_ssh=0
    local need_go=0

    if ! command -v ssh >/dev/null 2>&1 || ! command -v ssh-keygen >/dev/null 2>&1 || ! command -v ssh-copy-id >/dev/null 2>&1; then
        need_ssh=1
    fi
    if ! command -v go >/dev/null 2>&1; then
        need_go=1
    fi

    if is_termux; then
        local pkgs=()
        [ "$need_ssh" -eq 1 ] && pkgs+=("openssh")
        [ "$need_go" -eq 1 ] && pkgs+=("golang")
        if [ "${#pkgs[@]}" -gt 0 ]; then
            echo "Installing Termux packages: ${pkgs[*]}..."
            pkg update -y
            pkg install -y "${pkgs[@]}"
        fi
        return
    fi

    if [ "$need_ssh" -eq 1 ]; then
        if command -v apt-get >/dev/null 2>&1; then
            echo "Installing openssh-client..."
            if [ "$(id -u)" -eq 0 ]; then
                apt-get update && apt-get install -y openssh-client
            else
                sudo apt-get update && sudo apt-get install -y openssh-client
            fi
        elif command -v dnf >/dev/null 2>&1; then
            echo "Installing openssh-clients..."
            if [ "$(id -u)" -eq 0 ]; then
                dnf install -y openssh-clients
            else
                sudo dnf install -y openssh-clients
            fi
        elif command -v pacman >/dev/null 2>&1; then
            echo "Installing openssh..."
            if [ "$(id -u)" -eq 0 ]; then
                pacman -Sy --noconfirm openssh
            else
                sudo pacman -Sy --noconfirm openssh
            fi
        else
            echo "Error: OpenSSH client (ssh, ssh-keygen, ssh-copy-id) is required. Please install it manually." >&2
            exit 1
        fi
    fi

    if [ "$need_go" -eq 1 ]; then
        echo "Note: Go is not installed on this gateway."
        echo "Install Go (1.22+, tested with 1.26) from https://go.dev/dl/ and build with:"
        echo "  cd \"$REPO_ROOT\" && go build -o api-wol cmd/api/main.go"
    fi
}

echo "=== API-WOL Gateway Setup ==="
install_gateway_deps

if command -v go >/dev/null 2>&1 && [ -f "$REPO_ROOT/go.mod" ]; then
    echo "Building api-wol binary..."
    if (cd "$REPO_ROOT" && go build -o api-wol cmd/api/main.go); then
        echo "Built $REPO_ROOT/api-wol successfully."
    else
        echo "Warning: 'go build' failed. Make sure Go 1.22+ (or 1.26+) is installed and run:" >&2
        echo "  cd \"$REPO_ROOT\" && go build -o api-wol cmd/api/main.go" >&2
    fi
fi

mkdir -p ~/.ssh
chmod 700 ~/.ssh
if [ ! -f ~/.ssh/id_ed25519 ]; then
    echo "Generating SSH key (~/.ssh/id_ed25519)..."
    ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519
else
    echo "SSH key ~/.ssh/id_ed25519 already exists, keeping existing key."
fi

printf "\nGateway setup finished.\n"
read -rp "Do you want to link a target Linux machine now? [Y/n]: " link_now
case "$link_now" in
    [Nn]* )
        echo "You can link machines anytime by running: bash install/link.sh"
        ;;
    * )
        bash "$SCRIPT_DIR/link.sh"
        ;;
esac
