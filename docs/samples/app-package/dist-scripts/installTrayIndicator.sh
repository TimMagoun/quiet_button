#!/bin/sh

command_exists() {
  command -v "$1" >/dev/null 2>&1
}

run_as_root() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
    return 0
  fi

  if command_exists doas; then
    doas "$@"
    return $?
  fi

  if command_exists sudo; then
    sudo -n "$@"
    return $?
  fi

  echo "This script requires root privileges. Re-run as root or install sudo."
  exit 1
}

resolve_target_user() {
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
    printf '%s' "$SUDO_USER"
    return 0
  fi
  if [ -n "${DOAS_USER:-}" ] && [ "$DOAS_USER" != "root" ]; then
    printf '%s' "$DOAS_USER"
    return 0
  fi
  if [ -n "${PKEXEC_UID:-}" ]; then
    candidate=$(getent passwd "$PKEXEC_UID" | cut -d: -f1 || true)
    if [ -n "$candidate" ] && [ "$candidate" != "root" ]; then
      printf '%s' "$candidate"
      return 0
    fi
  fi
  for candidate in "${LOGNAME:-}" "${USER:-}"; do
    if [ -n "$candidate" ] && [ "$candidate" != "root" ] && id "$candidate" >/dev/null 2>&1; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  return 1
}

enable_gnome_extension() {
  target_user="$(resolve_target_user || true)"
  if [ -z "$target_user" ]; then
    return 1
  fi

  EXTENSION_LIST=$(su - "$target_user" -c "gnome-extensions list" 2>&1 || echo "")
  if echo "$EXTENSION_LIST" | grep -q "appindicatorsupport@rgcjonas.gmail.com"; then
    EXTENSION_INFO=$(su - "$target_user" -c "gnome-extensions info appindicatorsupport@rgcjonas.gmail.com" 2>&1 || echo "")
    if echo "$EXTENSION_INFO" | grep -q "Enabled: Yes"; then
      return 0
    fi
  fi
  return 0
}

if command_exists apt; then
  run_as_root apt update
  run_as_root apt install -y libappindicator3-1
  echo "Installed libappindicator with apt"
elif command_exists dnf; then
  run_as_root dnf install -y gnome-shell-extension-appindicator libappindicator-gtk3 ||
    run_as_root dnf install -y gnome-shell-extension-appindicator libayatana-appindicator-gtk3 ||
    run_as_root dnf install -y gnome-shell-extension-appindicator
  echo "Installed GNOME AppIndicator support with dnf"
  if command_exists gnome-extensions; then
    enable_gnome_extension
  fi
  echo "If the tray icon is still missing, enable AppIndicator in GNOME Extensions or restart GNOME Shell/session."
elif command_exists pacman; then
  run_as_root pacman -Sy --noconfirm libappindicator
  echo "Installed libappindicator with pacman"
elif command_exists zypper; then
  run_as_root zypper --non-interactive install libappindicator3-1
  echo "Installed libappindicator with zypper"
else
  echo "Unsupported Linux distribution for automatic tray indicator installation"
  exit 1
fi

echo "success"
