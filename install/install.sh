#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

printf "\nAPI-WOL Installer\n"
printf "[0] First install (setup gateway + link target machines)\n"
printf "[1] Link a target machine (SSH key + shutdown permissions)\n\n"

while true; do
    read -rp "Choice [0/1]: " choice
    case "$choice" in
        0)
            bash "$SCRIPT_DIR/first_install.sh"
            break
            ;;
        1)
            bash "$SCRIPT_DIR/link.sh"
            break
            ;;
        *)
            echo "Invalid choice '$choice'. Please enter 0 or 1."
            ;;
    esac
done
