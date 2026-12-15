#!/usr/bin/env bash
set -euo pipefail

for cmd in ssh ssh-keygen ssh-copy-id; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Error: '$cmd' not found. Run 'bash install/install.sh' (First install) or install OpenSSH first." >&2
        exit 1
    fi
done

mkdir -p ~/.ssh
chmod 700 ~/.ssh
if [ ! -f ~/.ssh/id_ed25519 ]; then
    echo "No SSH key found. Generating ~/.ssh/id_ed25519..."
    ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519
fi

if [ ! -f ~/.ssh/id_ed25519.pub ]; then
    echo "Error: public key ~/.ssh/id_ed25519.pub is missing." >&2
    exit 1
fi

pub_key="$(awk '{print $1 " " $2; exit}' ~/.ssh/id_ed25519.pub)"
if [[ ! "$pub_key" =~ ^[a-z0-9-]+\ [A-Za-z0-9+/=]+$ ]]; then
    echo "Error: invalid public key format in ~/.ssh/id_ed25519.pub." >&2
    exit 1
fi

link_one_machine() {
    local machine create_user target_user ssh_user remote_cmd test_out

    printf "\n=== Link Target Linux Machine ===\n"
    read -rp "Enter target machine IP (e.g. Tailscale 100.x.y.z) or hostname: " machine
    if [ -z "$machine" ] || [[ "$machine" =~ [[:space:]] ]]; then
        echo "Error: invalid IP or hostname." >&2
        return 1
    fi

    printf "\nUser on %s for shutdown commands:\n" "$machine"
    printf "[0] : Use an existing user (default)\n"
    printf "[1] : Create a new user\n"
    read -rp "Choice [0/1]: " create_user
    create_user="${create_user:-0}"

    if [ "$create_user" = "1" ]; then
        read -rp "Enter an existing SSH user (with sudo or root privileges) on $machine: " ssh_user
        read -rp "Enter new user name to create: " target_user
    elif [ "$create_user" = "0" ]; then
        read -rp "Enter existing user name on $machine: " target_user
        read -rp "Enter SSH user with sudo or root privileges [$target_user]: " ssh_user
        ssh_user="${ssh_user:-$target_user}"
    else
        echo "Error: invalid choice '$create_user'. Please enter 0 or 1." >&2
        return 1
    fi

    if [ -z "$ssh_user" ] || [[ "$ssh_user" =~ [[:space:]] ]]; then
        echo "Error: invalid SSH user name." >&2
        return 1
    fi

    if [[ ! "$target_user" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
        echo "Error: invalid Linux username '$target_user'." >&2
        return 1
    fi

    if [ "$create_user" = "0" ]; then
        if ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=5 "${target_user}@${machine}" true >/dev/null 2>&1; then
            echo "Passwordless SSH already configured for ${target_user}@${machine}."
        else
            echo "Copying gateway SSH key to ${target_user}@${machine}..."
            if ! ssh-copy-id -o StrictHostKeyChecking=accept-new -i ~/.ssh/id_ed25519.pub "${target_user}@${machine}"; then
                echo "Error: failed to copy SSH key to ${target_user}@${machine}." >&2
                return 1
            fi
        fi
    fi

    remote_cmd="set -e
export PATH=\"\$PATH:/usr/sbin:/sbin\"
if ! command -v sudo >/dev/null 2>&1; then
    echo \"Error: sudo must be installed on the target machine for API-WOL shutdown commands.\" >&2
    exit 1
fi
if [ \"\$(id -u)\" -eq 0 ]; then
    SUDO=\"\"
else
    SUDO=\"sudo\"
fi
if [ \"$create_user\" = \"1\" ]; then
    if id \"$target_user\" >/dev/null 2>&1; then
        echo \"User $target_user already exists on the target machine.\"
    elif command -v adduser >/dev/null 2>&1; then
        \$SUDO adduser \"$target_user\"
    else
        \$SUDO useradd -m -s /bin/bash \"$target_user\"
        \$SUDO passwd \"$target_user\"
    fi
    TARGET_HOME=\$(getent passwd \"$target_user\" | cut -d: -f6 || true)
    if [ -z \"\$TARGET_HOME\" ]; then
        TARGET_HOME=\$(awk -F: -v u=\"$target_user\" \"\\\$1 == u {print \\\$6}\" /etc/passwd)
    fi
    if [ -z \"\$TARGET_HOME\" ]; then
        echo \"Error: could not determine home directory for $target_user.\" >&2
        exit 1
    fi
    TARGET_GROUP=\$(id -gn \"$target_user\")
    \$SUDO mkdir -p \"\$TARGET_HOME/.ssh\"
    \$SUDO chmod 700 \"\$TARGET_HOME/.ssh\"
    \$SUDO touch \"\$TARGET_HOME/.ssh/authorized_keys\"
    \$SUDO chmod 600 \"\$TARGET_HOME/.ssh/authorized_keys\"
    if ! \$SUDO grep -qF \"$pub_key\" \"\$TARGET_HOME/.ssh/authorized_keys\"; then
        printf \"%s\n\" \"$pub_key\" | \$SUDO tee -a \"\$TARGET_HOME/.ssh/authorized_keys\" >/dev/null
    fi
    \$SUDO chown -R \"$target_user:\$TARGET_GROUP\" \"\$TARGET_HOME/.ssh\"
elif ! id \"$target_user\" >/dev/null 2>&1; then
    echo \"Error: user $target_user does not exist on the target machine.\" >&2
    exit 1
fi
TMP_FILE=\$(mktemp)
printf \"%s ALL=(ALL) NOPASSWD: /sbin/shutdown, /usr/sbin/shutdown\n\" \"$target_user\" > \"\$TMP_FILE\"
if \$SUDO visudo -cf \"\$TMP_FILE\"; then
    \$SUDO install -m 0440 -o root -g root \"\$TMP_FILE\" /etc/sudoers.d/tailscale-shutdown
else
    rm -f \"\$TMP_FILE\"
    exit 1
fi
rm -f \"\$TMP_FILE\""

    echo "Configuring user & shutdown permissions on $machine via ${ssh_user}@${machine}..."
    if ! ssh -t -o StrictHostKeyChecking=accept-new "${ssh_user}@${machine}" "sh -c '$remote_cmd'"; then
        echo "Error: failed to configure shutdown permissions on $machine." >&2
        return 1
    fi

    echo "Testing passwordless SSH connection to ${target_user}@${machine}..."
    if test_out=$(ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=5 "${target_user}@${machine}" whoami 2>&1); then
        echo "Success! Connected as '$test_out' on $machine with shutdown permissions configured."
    else
        echo "Connection test failed for ${target_user}@${machine}: $test_out" >&2
        return 1
    fi
}

while true; do
    link_one_machine || echo "Machine setup did not complete."

    while true; do
        printf "\n"
        read -rp "Do you want to link another machine? [y/N]: " yn
        case "$yn" in
            [Yy]* )
                break
                ;;
            [Nn]* | "" )
                echo "Done."
                exit 0
                ;;
            * )
                echo "Please answer yes (y) or no (n)."
                ;;
        esac
    done
done
