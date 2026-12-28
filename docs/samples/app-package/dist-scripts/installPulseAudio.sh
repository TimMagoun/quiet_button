#!/bin/sh

command_exists() {
  command -v "$1" >/dev/null 2>&1
}

run_as_root() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
    return
  fi

  if command_exists sudo; then
    sudo "$@"
    return
  fi

  echo "This script requires root privileges. Re-run as root or install sudo."
  exit 1
}

if command_exists apt; then
  run_as_root apt update
  run_as_root apt install -y pulseaudio pulseaudio-utils
  echo "Installed PulseAudio with apt"
elif command_exists dnf; then
  run_as_root dnf install -y pulseaudio pulseaudio-utils
  echo "Installed PulseAudio with dnf"
elif command_exists pacman; then
  run_as_root pacman -Sy --noconfirm pulseaudio pulseaudio-alsa
  echo "Installed PulseAudio with pacman"
elif command_exists zypper; then
  run_as_root zypper --non-interactive install pulseaudio pulseaudio-utils
  echo "Installed PulseAudio with zypper"
else
  echo "Unsupported Linux distribution for automatic PulseAudio installation"
  exit 1
fi

echo "success"
