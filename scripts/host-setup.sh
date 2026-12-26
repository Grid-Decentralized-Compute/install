#!/usr/bin/env bash
# One-shot setup for a Grid GPU host on Ubuntu 22.04, 24.04 or 26.04, with NVIDIA or AMD graphics cards. An NVIDIA card
# needs its driver installed already; an AMD card goes by the driver in Ubuntu's own kernel, which has to be a recent one.
# Safe to run again: every step checks before it changes anything.
#
#   bash host-setup.sh
#
# is all there is to type: no domain, no account and nothing to set on the router. The machine makes its own wallet and
# takes shared jobs. Cloudflare gives it a free https address (a "quick tunnel"), which is another one after every
# restart; the host then puts the new one on the chain by itself.
#
# On a terminal it asks what the host is paid in, which wallet its earnings go to, and for which price it works. Enter
# takes the default. Without a terminal it asks nothing. The settings below answer everything in advance.
#
# With a domain at Cloudflare the machine gets an address of its own that stays, and is offered for rent as a whole:
#
#   GRID_PUBLIC_URL=https://node1.example.com bash host-setup.sh
#
# A rig with several GPUs runs one host per card, each with its own wallet and listing, so the
# cards can check each other's swarm work and be rented one by one. Put {n} in the address for that:
#
#   GRID_PUBLIC_URL='https://rig1-{n}.example.com' bash host-setup.sh
#
# gives rig1-1, rig1-2, ... one per GPU, all served by a single tunnel. Keep {n} in the first label
# of the name (rig1-{n}.example.com, not gpu{n}.rig1.example.com): Cloudflare's free certificate
# covers one level of subdomain.
#
# Read it before running it. To stay on one version, set GRID_REF to a tag or commit.
#
# Settings (environment variables):
#   GRID_PUBLIC_URL      https address of the node's API on your own domain, served by a Cloudflare tunnel
#                                                                    (default: a free address, see above)
#   GRID_NAME            how the machine shows up in the market      (default host-1, or host-{n} per GPU;
#                                                                     letters, digits, . _ - and spaces)
#   GRID_NETWORKS        the networks it serves, all of them at once: base,robinhood or testnet
#                                                                    (default: those the Grid site shows)
#   GRID_PAID_IN         the currencies it is paid in, such as usdc,usdt   (default: every one of its networks)
#   GRID_PAYOUT_ADDRESS  a wallet of yours that earnings are sent to (default: they wait in the markets)
#   GRID_RENT_IN         the one market that offers the whole machine for rent, such as base-usdc
#                                                                    (default: the first it is paid in)
#   GRID_PRICE_PER_HOUR  rent of the whole machine per hour, in the currency of that market
#                                                                    (default 0.0005 ETH or 0.50 dollars)
#   GRID_SWARM_MIN_PRICE     the least it takes for one run of a shared task, in ETH    (default: more than its gas costs)
#   GRID_SWARM_MIN_PRICE_USD the same in dollars, for jobs paid in a dollar currency
#   GRID_DIRECT          1 = also rent out the whole machine by SSH, which needs two ports forwarded on the router (below)
#                            and publishes this network's public IP address in the listing on the chain, for good
#                        0 = shared jobs only, nothing to forward, no IP address published
#                                                                    (default 0, and 1 with GRID_PUBLIC_URL)
#   GRID_HOSTS           per GPU: use only the first this-many cards (default: all of them)
#   GRID_GPU_MAKER       nvidia or amd: whose cards to set up, on a machine that has both (default there: nvidia)
#   GRID_KEYS_FILE       file with one host wallet key per line, for wallets prepared in advance
#                        (default: new wallets are made here). It is deleted once every key in it is in a host's settings.
#   GRID_PRIVATE_KEY     the key of one wallet prepared in advance (0x and 64 hex characters), for a new machine with one
#                        host. A host that is set up keeps its wallet (default: a new wallet is made here)
#   GRID_TUNNEL_NAME     Cloudflare tunnel name                      (default grid-node1)
#   GRID_TUNNEL_CREDENTIALS  credentials file of a tunnel created on another computer, with its DNS
#                        records already in place. With it this machine never sees the Cloudflare login. The file is
#                        deleted once it is in place.
#   GRID_REPO            where the code comes from: an https address, or the path of a repository or git bundle on this
#                        machine that every user may read            (default: Grid's public repository)
#   GRID_REF             git tag or commit to run                    (default main)
#   GRID_AMD_EARLY       1 = set up AMD cards, which are in early access
#   PUBLIC_IP            this network's public IPv4 address          (default: detected)
#
# What it does: checks the GPU and its driver; turns Ubuntu's automatic security updates on where they are off; installs
# Docker, Node.js, cloudflared and, for NVIDIA cards, the
# NVIDIA Container Toolkit from their signed package repositories; creates a "grid" system user
# that runs the node (never your own account) with the code in /opt/grid; builds the rental image
# and proves the GPU works inside it; has AMD cards keep the programs on them apart; creates the
# "grid-rental" docker network and firewall rules that keep renters' containers off this machine's
# LAN and services; writes the settings of each host with its wallet; installs hardened systemd
# services for the nodes and the tunnel. A host that was set up for Grid's earlier contracts is moved
# to the new ones and keeps its wallet, name and ports.
#
# A machine that is for rent and has an address of its own also passes on requests for hosts that have none: its first
# host does that. GRID_RELAY=0 in the settings of that host turns it off.
#
# Ports, for host n (n = 1 on a single-host machine): API 7776+n on loopback (reached through the
# tunnel), renters' SSH 2221+n and peer-to-peer 4000+n on the public IP. Only those last two need
# forwarding on the router, and with GRID_DIRECT=0 nothing does. The tunnel of the free address reports how
# it is doing on port 7770, on loopback too.
set -euo pipefail

REPO_URL="${GRID_REPO:-https://github.com/Grid-Decentralized-Compute/install}"
GRID_DIR="/opt/grid"
GRID_USER="grid"
GRID_REF="${GRID_REF:-main}"
GRID_PRICE_PER_HOUR="${GRID_PRICE_PER_HOUR:-}"
GRID_PUBLIC_URL="${GRID_PUBLIC_URL:-}"
GRID_TUNNEL_NAME="${GRID_TUNNEL_NAME:-grid-node1}"
GRID_TUNNEL_CREDENTIALS="${GRID_TUNNEL_CREDENTIALS:-}"
GRID_DIRECT="${GRID_DIRECT:-}"
GRID_SWARM_MIN_PRICE="${GRID_SWARM_MIN_PRICE:-}"
GRID_SWARM_MIN_PRICE_USD="${GRID_SWARM_MIN_PRICE_USD:-}"
GRID_HOSTS="${GRID_HOSTS:-}"
GRID_KEYS_FILE="${GRID_KEYS_FILE:-}"
# Lists are taken as people type them: "USDC, USDT" is usdc,usdt.
tidy() { printf '%s' "$1" | tr -d '[:space:]' | tr 'A-Z' 'a-z'; }
GRID_NETWORKS="$(tidy "${GRID_NETWORKS:-}")"
GRID_RENT_IN="$(tidy "${GRID_RENT_IN:-}")"
GRID_GPU_MAKER="$(tidy "${GRID_GPU_MAKER:-}")"
# These are asked for on a terminal, unless they are given. Given and empty counts: "do not ask".
ASK_PAID_IN=1; if [ -n "${GRID_PAID_IN+given}" ]; then ASK_PAID_IN=0; fi
ASK_PAYOUT=1; if [ -n "${GRID_PAYOUT_ADDRESS+given}" ]; then ASK_PAYOUT=0; fi
GRID_PAID_IN="$(tidy "${GRID_PAID_IN:-}")"
GRID_PAYOUT_ADDRESS="${GRID_PAYOUT_ADDRESS:-}"
# {n} in the address means one host per GPU.
PER_GPU=0
if [[ "$GRID_PUBLIC_URL" == *"{n}"* ]]; then PER_GPU=1; fi
if [ "$PER_GPU" = 1 ]; then GRID_NAME="${GRID_NAME:-host-{n\}}"; else GRID_NAME="${GRID_NAME:-host-1}"; fi
# A name without {n} gets the number added, so six hosts never share one name.
if [ "$PER_GPU" = 1 ] && [[ "$GRID_NAME" != *"{n}"* ]]; then GRID_NAME="$GRID_NAME {n}"; fi
QUICK_TOOL=/usr/local/sbin/grid-quick
CUDA_TEST_IMAGE="nvidia/cuda:12.8.1-base-ubuntu24.04"
MIN_TOOLKIT="1.17.8"

STEP="the first checks"
step() { STEP="$*"; printf '\n\033[1m== %s\033[0m\n' "$*"; }
note() { printf '   %s\n' "$*"; }
# 97: fail was called inside $( ), where it can only end that part; the whole script then ends without a second message.
fail() { printf '\n\033[31mstopped: %s\033[0m\n' "$*" >&2; if [ "$BASHPID" = "$$" ]; then TOLD=1; exit 1; fi; exit 97; }
TOLD=""
WHY=""    # what the command that failed said, where the script kept it back
AT=""     # the line it was on
# Whatever else ends the script: which step it was, and that the same line goes on from there.
unexpected() {
  local code=$?
  [ "$code" != 0 ] || return 0
  if [ -z "$TOLD" ] && [ "$code" != 97 ]; then
    if [ "$code" = 130 ]; then WHY="you stopped it"; fi
    printf '\n\033[31mstopped in step "%s"%s: %s\033[0m\n' "$STEP" "${AT:+ (line $AT)}" "${WHY:-the last lines above say why}" >&2
    printf 'Running the same line again continues where it stopped. If it stops here again, the guide has more: https://grid-compute.gitbook.io/docs/guides/hosting\n' >&2
  fi
  exit 1
}
trap unexpected EXIT
trap 'exit 130' INT TERM
set -E
trap 'AT=$LINENO' ERR
have() { command -v "$1" >/dev/null 2>&1; }
as_grid() { sudo -u "$GRID_USER" -H "$@"; }
# Runs something in a folder of the checkout, as the grid user: nobody else may enter it.
in_grid() { local dir="$GRID_DIR/$1"; shift; as_grid sh -c 'cd "$1" && shift && exec "$@"' sh "$dir" "$@"; }
# Never a dialog in the middle of a run, such as Ubuntu's question which services to restart.
# A driver that was updated while the machine runs: its programs and the part in the kernel no longer fit together.
driver_fits() {
  case "${1,,}" in *"driver/library version mismatch"*)
    fail "the NVIDIA driver was just updated, and the machine has to be restarted before the card works again: sudo reboot, then run the same line again" ;;
  esac
}
# Shows the cards a container sees. $1 = the words before each, $2 = what is wrong if there is none, then what to run.
gpu_in_container() {
  local words="$1" wrong="$2" out seen
  shift 2
  out="$(sudo docker run --rm --gpus all "$@" 2>&1)" || { driver_fits "$out"; printf '%s\n' "$out" | tail -3 >&2; fail "$wrong"; }
  seen="$(printf '%s\n' "$out" | grep '^GPU ' || true)"
  if [ -z "$seen" ]; then driver_fits "$out"; printf '%s\n' "$out" | tail -3 >&2; fail "$wrong"; fi
  printf '%s\n' "$seen" | sed "s/^/   $words: /"
}
# Ubuntu's security updates bring new NVIDIA drivers now and then, and a driver that is replaced under a running machine
# takes the card away until the next restart. This script leaves those updates alone all the same: a driver held back
# while its kernel moves on cannot be built for the new kernel, which leaves the system's packages broken. So no package
# is held back, and the script and the host say plainly when a restart is due.
# The system's own update may be running right now. It has to end first: two cannot install at once.
updates_end() {
  local tries=0 still=0 at="" last=""
  have pgrep || return 0
  while pgrep -f '/unattended-upgrade( |$)|/apt[.]systemd[.]daily( |$)' >/dev/null; do
    if [ "$tries" = 0 ]; then note "waiting for the system's own update to finish. On a fresh machine that can take from some minutes to an hour"; fi
    tries=$((tries + 1))
    at="$(sudo tail -n 1 /var/log/dpkg.log 2>/dev/null || true)"
    if [ "$at" = "$last" ]; then still=$((still + 1)); else still=0; last="$at"; fi
    # It is waited for as long as it gets on: not when nothing has happened for 20 minutes.
    if [ "$still" -gt 120 ]; then break; fi
    # A sign of life every five minutes, with the package it is at.
    if [ $((tries % 30)) = 0 ]; then
      at="$(printf '%s\n' "$at" | awk '{ print ($3 == "status") ? $5 : $4 }')"
      note "still updating after $((tries / 6)) minutes${at:+, at the package ${at%%:*}}"
    fi
    sleep 10
  done
}
# Ubuntu updates itself in the background, on a fresh machine as soon as it is up, and only one program can install at a
# time. So this waits for it, for 15 to 45 minutes.
apt_get() {
  local out tries=0 mended=""
  while ! out="$(sudo env LC_ALL=C DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -qq -o DPkg::Lock::Timeout=10 "$@" 2>&1 >/dev/null)"; do
    case "$out" in
      *"Could not get lock"* | *"Unable to lock"* | *"Unable to acquire the dpkg"*)
        if [ "$tries" = 0 ]; then note "waiting for the system's own update to finish (this can take some minutes)"; fi
        tries=$((tries + 1))
        if [ "$tries" -gt 180 ]; then WHY="another program has been installing packages for a quarter of an hour or longer. Restart the machine"; return 1; fi
        sleep 5 ;;
      *"dpkg --configure -a"*)  # an installation was cut off earlier, and this is what dpkg asks for
        if [ -n "$mended" ]; then WHY="$out"; return 1; fi
        mended=1
        note "finishing an installation that was cut off earlier"
        sudo env LC_ALL=C DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a dpkg --configure -a >/dev/null 2>&1 || true ;;
      *) WHY="$(printf '%s\n' "$out" | grep '^E: ' | head -3 || true)"; WHY="${WHY:-${out:-apt-get $1 failed}}"; return 1 ;;
    esac
  done
}
# The address, name and settings file of host n. QUICK=1: the address is the free one, and only the tunnel knows it.
QUICK=0
host_url() { printf '%s' "${GRID_PUBLIC_URL//\{n\}/$1}"; }
host_name() { printf '%s' "${GRID_NAME//\{n\}/$1}"; }
host_env() { if [ "$PER_GPU" = 1 ]; then printf '%s' "$GRID_DIR/node/hosts/$1.env"; else printf '%s' "$GRID_DIR/node/.env"; fi; }
# The numbers of the hosts of a rig that have a settings file.
hosts_there() {
  local n
  for n in $(sudo ls "$GRID_DIR/node/hosts" 2>/dev/null | sed -n 's/^\([1-9][0-9]*\)[.].*/\1/p' | sort -nu); do
    if sudo test -f "$(host_env "$n")"; then echo "$n"; fi
  done
}
# What a settings file says about one setting ($2), without executing it as shell.
in_file() { sudo sed -n "s/^$2=//p" "$1" | tail -n 1 | tr -d "\"' \r"; }
in_order() { tr ',' '\n' <<<"$1" | sort -u | paste -sd, -; }
# The card a host is tied to. An NVIDIA card goes by its UUID; an AMD card by its PCI address, which people also write
# in capitals or without the zeros in front.
ADDRESS='^(([0-9a-f]{4,8}):)?([0-9a-f]{2}:[01][0-9a-f]\.[0-7])$'
card_of() {
  local card; card="$(in_file "$1" GRID_GPU)"
  if [[ "${card,,}" =~ $ADDRESS ]]; then printf '%04x:%s' "$((16#${BASH_REMATCH[2]:-0}))" "${BASH_REMATCH[3]}"; else printf '%s' "$card"; fi
}
# Whose card that is. Files from before AMD cards were possible do not say, and mean NVIDIA.
maker_of() {
  local maker; maker="$(tidy "$(in_file "$1" GRID_GPU_MAKER)")"
  if [ -z "$maker" ] && [[ "$(card_of "$1")" =~ $ADDRESS ]]; then maker=amd; fi
  printf '%s' "${maker:-nvidia}"
}

# The graphics cards of one maker (0x10de = NVIDIA, 0x1002 = AMD), driver or not, by PCI address. They are read
# from the kernel's own files, as is all the rest about AMD cards: nothing has to be installed to look at them.
cards_of() {
  local dir maker class
  for dir in /sys/bus/pci/devices/*; do
    [ -r "$dir/vendor" ] || continue
    read -r maker < "$dir/vendor"
    read -r class < "$dir/class"
    if [ "$maker" != "$1" ]; then continue; fi
    case "$class" in 0x0300* | 0x0302* | 0x0380* | 0x1200*) echo "${dir##*/}" ;; esac
  done
}
# AMD cards that Ubuntu's list of names may not have yet: device, revision, name. One device number covers several cards.
AMD_NAMES="7550,C0,AMD Radeon RX 9070 XT
7550,C2,AMD Radeon RX 9070 GRE
7550,C3,AMD Radeon RX 9070
7590,C0,AMD Radeon RX 9060 XT
7590,C1,AMD Radeon RX 9060 XT LP
7590,C7,AMD Radeon RX 9060
7590,CF,AMD Radeon RX 9050
7590,DF,AMD Radeon RX 9050 4GB
7551,C0,AMD Radeon AI PRO R9700
7551,C1,AMD Radeon AI PRO R9700S
7551,C8,AMD Radeon AI PRO R9600D
744C,C8,AMD Radeon RX 7900 XTX
744C,CC,AMD Radeon RX 7900 XT
744C,CE,AMD Radeon RX 7900 GRE
747E,C8,AMD Radeon RX 7800 XT
747E,FF,AMD Radeon RX 7700 XT
747E,DB,AMD Radeon RX 7700
7480,CF,AMD Radeon RX 7600
7480,C0,AMD Radeon RX 7600 XT
7448,00,AMD Radeon PRO W7900
744A,00,AMD Radeon PRO W7900 Dual Slot
744B,00,AMD Radeon PRO W7900D
745E,CC,AMD Radeon PRO W7800
7449,00,AMD Radeon PRO W7800 48GB
7470,00,AMD Radeon PRO W7700
7460,00,AMD Radeon PRO V710
7461,00,AMD Radeon PRO V710
73A3,00,AMD Radeon PRO W6800
73A1,00,AMD Radeon PRO V620
738C,01,AMD Instinct MI100
740F,02,AMD Instinct MI210
740C,01,AMD Instinct MI250X
7408,00,AMD Instinct MI250X
74A0,00,AMD Instinct MI300A
74A1,00,AMD Instinct MI300X
74B5,00,AMD Instinct MI300X VF
74A5,00,AMD Instinct MI325X
75A0,00,AMD Instinct MI350X
75A8,00,AMD Instinct MI350P
75A3,00,AMD Instinct MI355X"
amd_name() { # $1 = device, $2 = revision, as the kernel writes them (0x744c, 0xc8)
  local id="${1#0x},${2#0x}" list=/usr/share/libdrm/amdgpu.ids name
  [ -r "$list" ] || list=/dev/null
  name="$(awk -v want="${id^^}" '{ id = $0; gsub(/[ \t]/, "", id); id = toupper(id) }
    id ~ /^[0-9A-F]+,[0-9A-F],/ { sub(/,/, ",0", id) }  # some lists write revision 0 with one digit
    index(id, want ",") == 1 { sub(/^[^,]*,[^,]*,[ \t]*/, ""); print; exit }' - "$list" <<<"$AMD_NAMES")"
  # "AMD Instinct MI250X / MI250" is one card with two names, and a job can ask for one model only.
  name="${name%% / *}"
  printf '%s' "${name:-AMD card ${1#0x}:${2#0x}}"
}
AMD_SUPPORTS="Radeon RX 7000 and RX 9000, Radeon PRO W7000, W6800 and V620, Radeon AI PRO R9000 and Instinct MI cards, but not the RX 7600 XT, PRO W7600 and PRO W7500"
# Whether AMD names a card on its list for this software. Another one, such as an RX 6800 XT, is tried all the same.
on_the_list() {
  case "${1^^}" in
    *"RX 7600 XT"* | *W7600* | *W7500*) return 1 ;;
    *"RX 7"* | *"RX 9"* | *" W7"* | *W6800* | *V620* | *V710* | *R9[67]00* | *INSTINCT*) return 0 ;;
    *) return 1 ;;
  esac
}
KERNEL="$(uname -r)"
# Whether the kernel is this old or newer. Its last word (generic) goes first: dpkg would compare it instead of the build.
kernel_from() { dpkg --compare-versions "${KERNEL%-*}" ge "$1"; }
# Whether the kernel clears a card's memory before another program gets it: yes, no, or nothing when its number does not
# tell. With one that does not, a job could read what the owner's desktop left there, and what a job prints is public.
# Linux does it since 7.1 and Ubuntu's kernels since these builds. Kernels made by others count in their own way, and so
# does AMD's own driver package, which has this file.
clears_memory() {
  if [ -e /sys/module/amdgpu/version ]; then return; fi
  if kernel_from 7.1; then echo yes; return; fi
  if ! [[ "$KERNEL" =~ ^[0-9]+[.][0-9]+[.]0-[0-9]{1,3}-(generic|lowlatency)$ ]]; then return; fi
  if kernel_from 7.0.0-28 || { [[ "$KERNEL" == 6.8.* ]] && kernel_from 6.8.0-136; }; then echo yes; else echo no; fi
}
# What keeps an AMD card from working here, as a sentence for its owner. Says nothing about one that can work.
amd_trouble() { # $1 = name, $2 = device, $3 = its driver, $4 = its render node
  local need=5.15 instinct="" runs="" old="" clears blocked
  clears="$(clears_memory)"
  blocked="$(grep -lsE '^[[:space:]]*blacklist[[:space:]]+amdgpu' /etc/modprobe.d/*.conf | paste -sd' ' -)"
  case "$2" in
    0x6* | 0x73[0-6]*) echo "AMD's compute software does not support the $1. It supports $AMD_SUPPORTS"; return ;;
    # The first Linux that drives the card.
    0x744* | 0x745* | 0x748* | 0x749*) need=5.19 ;;
    0x746* | 0x747*) need=6.1 ;;
    0x755* | 0x759*) need=6.11 ;;
    0x738* | 0x740*) instinct=1 ;;
    0x74[ab]*) need=6.5 instinct=1 ;;
    0x75[ab]*) need=6.14 instinct=1 ;;
  esac
  if [ "$3" = amdgpu ] && [ -n "$4" ]; then runs=1; elif ! kernel_from "$need"; then old=1; fi
  # Of Ubuntu's kernels before 7.0 only the last builds of 6.8 clear a card's memory, and on 24.04 AMD lists 6.8 for its
  # Instinct cards alone.
  if [ -n "$clears" ] && ! kernel_from 7.0; then
    if [[ "$KERNEL" != 6.8.* ]] || { [ "${VERSION_ID:-}" != 22.04 ] && [ -z "$instinct" ]; }; then old=1; fi
  fi
  if [ "$3" = vfio-pci ]; then
    echo "the $1 is set aside for a virtual machine (driver vfio-pci). Give it back to this system, reboot, then run this again"
  elif [ -n "$old" ]; then
    if [ "${VERSION_ID:-}" = 24.04 ] || { [ "${VERSION_ID:-}" = 22.04 ] && [[ "$need" != 6.1? ]]; }; then
      echo "the $1 needs a newer kernel than this machine's $KERNEL. Install it (sudo apt-get install --install-recommends linux-generic-hwe-$VERSION_ID), reboot, then run this again"
    elif [ "${ID:-}" = ubuntu ]; then
      echo "the $1 needs Ubuntu 24.04 or 26.04, and this machine has ${VERSION_ID:-another one}. Upgrade it, then run this again"
    else
      echo "the $1 needs Linux $need or newer, and this machine runs $KERNEL. Install a newer kernel, reboot, then run this again"
    fi
  elif [ "$clears" = no ]; then
    echo "the kernel of this machine ($KERNEL) does not clear the card's memory between programs. Install the updates (sudo apt-get update && sudo apt-get full-upgrade), reboot, then run this again"
  elif [ -n "$runs" ]; then
    if [ ! -e /dev/kfd ]; then
      echo "the kernel of this machine ($KERNEL) lacks the part that programs compute with on an AMD card (/dev/kfd). Start it with Ubuntu's own kernel, then run this again"
    elif ! grep -qsx "drm_render_minor ${4#renderD}" /sys/class/kfd/kfd/topology/nodes/*/properties; then
      echo "this machine sees the $1 but cannot compute on it in the slot it is in. Turn on Above 4G Decoding in the BIOS, put the card straight into the mainboard instead of on a riser, then run this again"
    fi
  elif ! modinfo amdgpu >/dev/null 2>&1; then
    echo "the driver for AMD cards is missing. Install it (sudo apt-get install linux-modules-extra-$KERNEL), reboot, then run this again"
  elif [ -n "$blocked" ]; then
    echo "this system is told not to start the driver for AMD cards. Take the line \"blacklist amdgpu\" out of $blocked, run sudo update-initramfs -u, reboot, then run this again"
  elif grep -qsw nomodeset /proc/cmdline; then
    echo "this system starts with the option nomodeset, which keeps the driver for AMD cards off. Take it out of /etc/default/grub, run sudo update-grub, reboot, then run this again"
  else
    echo "the driver did not start the $1. Install the newest firmware (sudo apt-get update && sudo apt-get install linux-firmware), reboot, then run this again. If it stays like this, sudo dmesg | grep amdgpu says why"
  fi
}
# The card that the settings of the first host name, if there are any.
own_card() { if sudo test -f "$(host_env 1)"; then card_of "$(host_env 1)"; fi; }
# The AMD cards of a host that has the machine to itself: the one its settings name, else all that are like the one with
# the most memory. A listing names one model, so the node goes by the same rule. While its own card is there and does not
# work, the host gets none: another one would go out at the wrong price.
cards_of_one_host() {
  local card own best=""
  own="$(own_card)"
  if [ -n "$own" ] && [ -n "${AMD_WHY[$own]:-}" ]; then return; fi
  for card in "${AMD_CARDS[@]}"; do
    if [ "$card" = "$own" ]; then echo "$card"; return; fi
    if [ -z "$best" ] || [ "${AMD_GB[$card]}" -gt "${AMD_GB[$best]}" ]; then best="$card"; fi
  done
  for card in "${AMD_CARDS[@]}"; do
    if [ "${AMD_NAME[$card]}, ${AMD_GB[$card]}" = "${AMD_NAME[$best]}, ${AMD_GB[$best]}" ]; then echo "$card"; fi
  done
}
NUMBERS=(1)  # the hosts this run looks after
ON=(1)       # those of them that work afterwards
CARD=()      # for AMD: the card of each host, by the host's number
OFF=()       # and for a host that gets none, the reason
# Gives the hosts of a rig their AMD cards. A host keeps the one its settings name. When that one is gone, or a host with
# a lower number has it too, the host gets one that nobody has. If there is none, or its own card is there and does not
# work, it stays as it is, and off. New hosts get what is left.
plan_hosts() { # $1 = the highest number a host may have
  local n had card taken=" "
  local -a named=()
  NUMBERS=() ON=() CARD=() OFF=()
  for n in $(hosts_there); do
    had="$(card_of "$(host_env "$n")")"
    named[$n]="$had"
    if ! [[ "$had" =~ $ADDRESS ]] || [[ "$taken" == *" $had "* ]]; then continue; fi
    taken="$taken$had "
    if [ "$n" -le "$1" ] && [[ " ${CARDS[*]} " == *" $had "* ]]; then CARD[$n]="$had"; fi
  done
  for n in $(seq 1 "$1"); do
    had="${named[$n]:-}"
    if [ -n "$had" ] && [ -n "${AMD_WHY[$had]:-}" ]; then
      OFF[$n]="its card at $had cannot be used right now. ${AMD_WHY[$had]^}"
    elif [ -z "${named[$n]+there}" ] || { [[ "$had" =~ $ADDRESS ]] && [ -z "${CARD[$n]:-}" ]; }; then
      for card in "${CARDS[@]}"; do
        if [[ "$taken" != *" $card "* ]]; then CARD[$n]="$card"; taken="$taken$card "; break; fi
      done
      if [ -z "${CARD[$n]:-}" ]; then
        if [ -z "${named[$n]+there}" ]; then continue; fi
        if [[ " ${CARDS[*]} " == *" $had "* ]]; then OFF[$n]="another host has the card at $had, and no other one is free"
        else OFF[$n]="there is no AMD card at $had any more, and no other one is free. Put one in, then run this again"; fi
      fi
    fi
    NUMBERS+=("$n")
    if [ -z "${OFF[$n]:-}" ]; then ON+=("$n"); fi
  done
  if [ "${#ON[@]}" = 0 ]; then
    for n in "${NUMBERS[@]}"; do fail "host $n stays off: ${OFF[$n]}"; done
    fail "every AMD card of this machine has a host already"
  fi
}
# Has the driver keep the programs on an AMD card apart. Otherwise one can read what another left in the card's fast
# memory (AMD-SB-6010). The driver can do it since Linux 6.12 and does not until it is told: here for now, and by a rule for
# every start of the machine. A card that is split into parts takes a number for each part; 0 is off, and 3 leaves out the
# cleaning. The driver cleans only when the card's firmware is new enough, and then it has a second file.
keep_apart() { # $1 = card
  local at="/sys/bus/pci/devices/$1" on
  [ -e "$at/enforce_isolation" ] || return 1
  on="$(sed 's/[03]/1/g' "$at/enforce_isolation")"
  if [ "$(cat "$at/enforce_isolation")" != "$on" ]; then
    echo "$on" | sudo tee "$at/enforce_isolation" >/dev/null 2>&1 || return 1
  fi
  sudo mkdir -p /etc/udev/rules.d
  sudo tee "/etc/udev/rules.d/70-grid-${1//[:.]/-}.rules" >/dev/null <<EOF
# Written by Grid's host-setup.sh: keeps the programs on this AMD card apart (AMD-SB-6010).
ACTION!="remove", SUBSYSTEM=="pci", KERNEL=="$1", TEST=="enforce_isolation", ATTR{enforce_isolation}="$on"
EOF
  [ -e "$at/run_cleaner_shader" ]
}

step "Checking this machine and the settings"
[ "$(id -u)" -ne 0 ] || fail "you are root, and this has to run as a normal user with sudo rights. To make one:
     adduser me && usermod -aG sudo me && su - me
   Choose a password, press Enter at the other questions, then paste the same line again. If there is such a user already, su - and its name is enough"
# A machine that is set up already is updated as it is: its settings say how it is reached and what it offers.
if [ -z "$GRID_PUBLIC_URL" ]; then
  if sudo test -f "$GRID_DIR/node/.env"; then
    GRID_PUBLIC_URL="$(in_file "$GRID_DIR/node/.env" GRID_PUBLIC_URL)"
    if [ "$GRID_PUBLIC_URL" = none ]; then GRID_PUBLIC_URL=""; fi
  elif n="$(PER_GPU=1 hosts_there)" && [ -n "$n" ]; then
    n="${n%%[!0-9]*}"  # the first of them
    fail "this machine has one host per GPU. Run this again with their address, and {n} where the number of the host is: GRID_PUBLIC_URL='https://rig1-{n}.example.com' bash host-setup.sh (host $n has $(in_file "$(PER_GPU=1 host_env "$n")" GRID_PUBLIC_URL))"
  fi
  if [ -z "$GRID_PUBLIC_URL" ]; then QUICK=1; fi
fi
DIRECT_GIVEN="$GRID_DIRECT"
if [ -z "$GRID_DIRECT" ] && [ "$PER_GPU" = 0 ] && sudo test -f "$GRID_DIR/node/.env"; then
  GRID_DIRECT="$(in_file "$GRID_DIR/node/.env" GRID_DIRECT)"
  GRID_DIRECT="${GRID_DIRECT:-1}"
fi
GRID_DIRECT="${GRID_DIRECT:-$((1 - QUICK))}"
[ "$QUICK" = 1 ] || [[ "$(host_url 1)" =~ ^https://[A-Za-z0-9.-]+$ ]] || fail "GRID_PUBLIC_URL is the https address this node will have, e.g. https://node1.example.com (or https://rig1-{n}.example.com for one host per GPU). Without it the machine gets a free one"
[[ "$(host_name 1)" =~ ^[A-Za-z0-9\ ._-]{1,48}$ ]] || fail "GRID_NAME may use letters, digits, spaces, dots, dashes and underscores (48 at most)"
[[ "$GRID_DIRECT" =~ ^[01]$ ]] || fail "GRID_DIRECT is 1 (SSH rentals and swarm work) or 0 (swarm work only)"
for name in GRID_SWARM_MIN_PRICE GRID_SWARM_MIN_PRICE_USD; do
  [[ -z "${!name}" || "${!name}" =~ ^[0-9]+(\.[0-9]+)?$ ]] || fail "$name must be a number, e.g. 0.00001 (ETH) or 0.02 (dollars)"
done
[[ -z "$GRID_HOSTS" || "$GRID_HOSTS" =~ ^[1-9][0-9]?$ ]] || fail "GRID_HOSTS is a number of hosts, e.g. 4"
[[ "$GRID_GPU_MAKER" =~ ^(nvidia|amd)?$ ]] || fail "GRID_GPU_MAKER is nvidia or amd"
[ -z "$GRID_KEYS_FILE" ] || [ -r "$GRID_KEYS_FILE" ] || fail "GRID_KEYS_FILE=$GRID_KEYS_FILE cannot be read"
[ -z "$GRID_TUNNEL_CREDENTIALS" ] || [ -r "$GRID_TUNNEL_CREDENTIALS" ] || fail "GRID_TUNNEL_CREDENTIALS=$GRID_TUNNEL_CREDENTIALS cannot be read"
[[ -z "$GRID_PRICE_PER_HOUR" || "$GRID_PRICE_PER_HOUR" =~ ^[0-9]+(\.[0-9]+)?$ ]] || fail "GRID_PRICE_PER_HOUR must be a number, e.g. 0.0005 (ETH) or 0.50 (dollars)"
[ -z "${GRID_CHAIN_ID:-}" ] || fail "GRID_CHAIN_ID is gone. Networks have names now: GRID_NETWORKS=base,robinhood (one host serves both) or GRID_NETWORKS=testnet"
[[ -z "$GRID_NETWORKS" || "$GRID_NETWORKS" =~ ^[a-z]+(,[a-z]+)*$ ]] || fail "GRID_NETWORKS is a list of networks: base,robinhood or testnet"
[[ -z "$GRID_PAID_IN" || "$GRID_PAID_IN" =~ ^[a-z0-9]+(,[a-z0-9]+)*$ ]] || fail "GRID_PAID_IN is a list of currencies, e.g. usdc,usdt"
[[ -z "$GRID_RENT_IN" || "$GRID_RENT_IN" =~ ^[a-z]+-[a-z0-9]+$ ]] || fail "GRID_RENT_IN is one market, e.g. base-usdc"
[[ -z "$GRID_PAYOUT_ADDRESS" || "$GRID_PAYOUT_ADDRESS" =~ ^0x[0-9a-fA-F]{40}$ ]] || fail "GRID_PAYOUT_ADDRESS is the address of a wallet: 0x and 40 characters"
[[ "$GRID_REF" =~ ^[A-Za-z0-9._/-]+$ ]] || fail "GRID_REF must be a tag, branch or commit"
[[ "$REPO_URL" =~ ^(https:/)?/[A-Za-z0-9._~:/-]+$ ]] || fail "GRID_REPO is an https address, or a path on this machine that starts with /"
[[ "$REPO_URL" == https://* || -r "$REPO_URL" ]] || fail "GRID_REPO=$REPO_URL cannot be read"
. /etc/os-release
[ "${ID:-}" = "ubuntu" ] || note "this script is written for Ubuntu; ${PRETTY_NAME:-this system} may need changes"
# The NVIDIA cards of this machine that work, through the tool of their driver. A host for one card is tied to the
# card's UUID, which stays the same when another card is moved or removed.
if have nvidia-smi; then driver_fits "$(nvidia-smi -L 2>&1 || true)"; fi
mapfile -t NVIDIA_CARDS < <(nvidia-smi --query-gpu=uuid --format=csv,noheader 2>/dev/null | tr -d ' \r' | sed -n '/^GPU-/p')
NVIDIA_SEEN="$(cards_of 0x10de)"
# The AMD cards. Graphics that are part of a processor are not a card to offer: their numbers begin with 1 or 9.
AMD_FOUND=()  # the PCI addresses of all of them; a host is tied to one, and it stays while no card is moved
AMD_CARDS=()  # of those that can work
declare -A AMD_NAME AMD_GB AMD_NODE
declare -A AMD_WHY=()  # for each of the others, what keeps it from working
for card in $(cards_of 0x1002); do
  dir="/sys/bus/pci/devices/$card"
  device="$(cat "$dir/device")"
  case "$device" in 0x1* | 0x9*) continue ;; esac
  name="$(amd_name "$device" "$(cat "$dir/revision")")"
  node="$(ls "$dir/drm" 2>/dev/null | sed -n '/^renderD/{p;q}' || true)"
  AMD_FOUND+=("$card")
  AMD_NAME[$card]="$name"
  why="$(amd_trouble "$name" "$device" "$(sed -n 's/^DRIVER=//p' "$dir/uevent")" "$node")"
  if [ -n "$why" ]; then AMD_WHY[$card]="$why"; continue; fi
  AMD_CARDS+=("$card")
  AMD_GB[$card]="$(awk '{ printf "%.0f", $1 / 1073741824 }' "$dir/mem_info_vram_total")"
  AMD_NODE[$card]="/dev/dri/$node"
done
# Whose cards this run sets up: what it was told, else what this machine was set up for before, else the only
# maker there is, else NVIDIA.
maker_told="$GRID_GPU_MAKER"
if [ -z "$GRID_GPU_MAKER" ] && [ "${#AMD_FOUND[@]}" -gt 0 ]; then
  if sudo test -f "$(host_env 1)" && [ "$(maker_of "$(host_env 1)")" = amd ]; then
    GRID_GPU_MAKER=amd
  elif [ "${#NVIDIA_CARDS[@]}" = 0 ] && [ -z "$NVIDIA_SEEN" ]; then
    GRID_GPU_MAKER=amd
  elif [ "${#NVIDIA_CARDS[@]}" = 0 ] && [ "${#AMD_CARDS[@]}" -gt 0 ]; then
    fail "this machine has an AMD card, and an NVIDIA card without a driver. For the AMD card, run this again with GRID_GPU_MAKER=amd. For the NVIDIA card, install its driver (sudo ubuntu-drivers install), reboot, then run this again"
  fi
fi
MAKER="${GRID_GPU_MAKER:-nvidia}"
# A host with an AMD card that is set up already is updated like any other.
if [ "$MAKER" = amd ] && [ "${GRID_AMD_EARLY:-}" != 1 ] && { [ -n "$maker_told" ] || [ "${#AMD_CARDS[@]}" -gt 0 ]; } &&
  ! { sudo test -f "$(host_env 1)" && [ "$(maker_of "$(host_env 1)")" = amd ]; }; then
  fail "AMD cards are in early access: the first ones are being connected one by one. Tell us your card at https://gridcompute.net/host and we will get you started. To try it on your own now, run this again with GRID_AMD_EARLY=1. Nothing was changed on this machine"
fi
if [ "$MAKER" = amd ]; then
  RENTAL_IMAGE=grid-rental-amd
  if [ "$PER_GPU" = 1 ]; then CARDS=("${AMD_CARDS[@]}"); else mapfile -t CARDS < <(cards_of_one_host); fi
  mine=AMD other=NVIDIA
else
  RENTAL_IMAGE=grid-rental
  CARDS=("${NVIDIA_CARDS[@]}")
  mine=NVIDIA other=AMD
fi
if [ "${#CARDS[@]}" = 0 ]; then
  [ ! -e /dev/dxg ] || fail "this is Ubuntu inside Windows. An NVIDIA card works here once its driver is installed in Windows. AMD cards need Ubuntu itself for now. With a card that AMD's compute software supports ($AMD_SUPPORTS), install Ubuntu 24.04 on this computer and run this there"
  if [ "$MAKER" = nvidia ] && [ -n "$NVIDIA_SEEN" ]; then fail "no NVIDIA driver. Install one (sudo ubuntu-drivers install), reboot, then run this again"; fi
  if [ "$MAKER" = amd ]; then
    for card in $(own_card) "${AMD_FOUND[@]}"; do [ -z "${AMD_WHY[$card]:-}" ] || fail "${AMD_WHY[$card]}"; done
  fi
  if [ -z "$GRID_GPU_MAKER" ]; then mine="NVIDIA or AMD"; fi
  fail "no $mine graphics card found in this machine (graphics built into the processor do not count)"
fi
if [ "$MAKER" = amd ]; then
  for card in "${CARDS[@]}"; do note "GPU $card, ${AMD_NAME[$card]}, ${AMD_GB[$card]} GB"; done
  for card in "${AMD_FOUND[@]}"; do
    if [ -n "${AMD_WHY[$card]:-}" ]; then
      note "left out: ${AMD_WHY[$card]}"
    elif [[ " ${CARDS[*]} " != *" $card "* ]]; then
      note "left out: the ${AMD_NAME[$card]} ($card). One host offers cards of one model; with {n} in GRID_PUBLIC_URL every card gets a host of its own"
    elif [[ "${AMD_NAME[$card]}" != "AMD card "* ]] && ! on_the_list "${AMD_NAME[$card]}"; then
      note "AMD's list for its compute software does not have the ${AMD_NAME[$card]}. This tries the card and tells you"
    fi
  done
  note "kernel $KERNEL"
  if [ -e /sys/module/amdgpu/version ]; then
    note "this machine runs AMD's own driver package. Keep it up to date: the newer ones clear a card's memory between programs"
  elif [ -z "$(clears_memory)" ]; then
    note "its version does not tell whether it clears a card's memory between programs. Linux 7.1 and Ubuntu's current kernels do"
  fi
else
  driver="$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | sed -n 1p | tr -d ' ')"
  [ "${driver%%.*}" -ge 570 ] || fail "driver $driver is too old; RTX 50-series cards and CUDA 12.8 need 570 or newer"
  nvidia-smi --query-gpu=index,name,memory.total --format=csv,noheader | sed 's/^/   GPU /'
  note "driver $driver"
  if [ "${#AMD_FOUND[@]}" -gt 0 ]; then
    also="$(for card in "${AMD_FOUND[@]}"; do printf '%s, ' "${AMD_NAME[$card]}"; done)"
    note "also in this machine: ${also%, }. The hosts here use NVIDIA cards; GRID_GPU_MAKER=amd sets up AMD cards instead"
  fi
fi
HOSTS=1
if [ "$QUICK" = 1 ] && [ "${#CARDS[@]}" -gt 1 ]; then
  note "${#CARDS[@]} cards: one host offers them together and runs one task at a time. A host for every card needs an address of your own, with {n} in GRID_PUBLIC_URL"
fi
if [ "$MAKER" = amd ] && [ "$(own_card)" != none ]; then CARD[1]="${CARDS[0]}"; fi
if [ "$PER_GPU" = 1 ]; then
  HOSTS="${#CARDS[@]}"
  if [ "$MAKER" = amd ]; then
    # A host stays while its card is out of order, or out of the machine.
    HOSTS="${#AMD_FOUND[@]}"
    for n in $(hosts_there); do if [ "$n" -gt "$HOSTS" ] && [ "$(maker_of "$(host_env "$n")")" = amd ]; then HOSTS="$n"; fi; done
  fi
  if [ -n "$GRID_HOSTS" ]; then
    [ "$GRID_HOSTS" -le "$HOSTS" ] || fail "GRID_HOSTS=$GRID_HOSTS but this machine has $HOSTS GPU(s)"
    HOSTS="$GRID_HOSTS"
  fi
  if [ "$MAKER" = amd ]; then
    MOST="$HOSTS"
    plan_hosts "$MOST"
    HOSTS="${NUMBERS[-1]}"
  else
    mapfile -t NUMBERS < <(seq 1 "$HOSTS")
    ON=("${NUMBERS[@]}")
  fi
  note "one host per GPU: $HOSTS host(s), $(host_url 1) to $(host_url "$HOSTS")"
  ram_gb="$(awk '/MemTotal/ { printf "%d", $2 / 1048576 }' /proc/meminfo)"
  cores="$(nproc)"
  note "each host gets about $((ram_gb * 8 / 10 / HOSTS)) GB of RAM and $(( (cores - 1) / HOSTS > 0 ? (cores - 1) / HOSTS : 1 )) CPU core(s) for its containers ($ram_gb GB, $cores cores in all)"
  [ $((ram_gb / HOSTS)) -ge 8 ] || note "that is little memory per GPU: jobs that load large models need more RAM than this"
  [ "$cores" -gt "$HOSTS" ] || note "fewer CPU cores than hosts: the hosts will share cores while tasks start up"
fi
# A host keeps its settings file between runs. That file says where its money comes from and goes to, so
# one that says something else than this run was told is neither kept silently nor changed silently.
MONEY=(GRID_NETWORKS GRID_PAID_IN GRID_PAYOUT_ADDRESS)
declare -A GIVEN
for name in "${MONEY[@]}"; do GIVEN[$name]="${!name}"; done
KEPT=()  # hosts that stay as they are
OLD=()   # hosts set up for Grid's earlier contracts, whose files name a chain by its number
for n in "${NUMBERS[@]}"; do
  f="$(host_env "$n")"
  sudo test -f "$f" 2>/dev/null || continue
  if [ "$(maker_of "$f")" != "$MAKER" ]; then
    lines="GRID_GPU_MAKER=$MAKER, GRID_DOCKER_IMAGE=$RENTAL_IMAGE"
    if [ "$PER_GPU" = 1 ]; then lines="$lines, GRID_GPU=${CARDS[$((n - 1))]:-${CARDS[0]}}"; fi
    fail "host $n works with an $other card, and this run is for $mine cards. To keep it that way, run this again with GRID_GPU_MAKER=$(maker_of "$f"). To give it the $mine card, put these lines into $f in place of the ones there (sudo nano $f) and run this again: $lines"
  fi
  if [ -z "$(in_file "$f" GRID_NETWORKS)" ]; then
    OLD+=("$n")
    note "host $n was set up for Grid's earlier contracts: it is moved to the new ones and keeps its wallet, name and ports"
    continue
  fi
  KEPT+=("$n")
  for name in "${MONEY[@]}"; do
    was="$(in_file "$f" "$name")"
    if [ -z "${GIVEN[$name]}" ] || [ -z "$was" ] || [ "$(in_order "$was")" = "$(in_order "${GIVEN[$name]}")" ]; then continue; fi
    fail "host $n has $name=$was in $f, and this run was told ${GIVEN[$name]}. If the new value is right, change that line (sudo nano $f) and run this again. If not, run this again without $name"
  done
done
# A card added to a rig works for the same money as the cards that are there.
if [ "${#KEPT[@]}" -gt 0 ]; then
  for name in "${MONEY[@]}"; do
    [ -n "${!name}" ] || printf -v "$name" '%s' "$(in_file "$(host_env "${KEPT[0]}")" "$name")"
  done
fi
# The new node knows nothing of a rental on the earlier contracts and would clear its container away. Those
# containers were named by a number alone.
if have docker; then
  rented="$(sudo docker ps --format '{{.Names}}' 2>/dev/null | grep -E '^grid-rental-[0-9]+$' | paste -sd' ' - || true)"
  [ -z "$rented" ] || fail "somebody is renting this machine on the earlier contracts ($rented). The node that runs now looks after them; run this again when the rental is over"
fi
free_gb="$(df -BG --output=avail / | tail -1 | tr -dc '0-9')"
[ "$free_gb" -ge 60 ] || note "only ${free_gb} GB free; container images and renters' work need room (100 GB+ is comfortable)"

step "Base packages and automatic security updates"
updates_end
if [ "$MAKER" = nvidia ]; then driver_fits "$(nvidia-smi -L 2>&1 || true)"; fi
apt_get update
apt_get install -y ca-certificates curl gnupg git iptables unattended-upgrades
if [ "$MAKER" = amd ]; then apt_get install -y libdrm-common; fi  # the names of AMD's cards
sudo dpkg-reconfigure -f noninteractive unattended-upgrades >/dev/null 2>&1 || true

step "Docker"
if ! have docker; then
  sudo install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" \
    | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
  apt_get update
  apt_get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin
fi
sudo systemctl enable --now docker >/dev/null
note "$(sudo docker version --format 'Docker {{.Server.Version}}')"

if [ "$MAKER" = nvidia ]; then
  step "NVIDIA Container Toolkit"
  # A machine that has the source of these packages already keeps its own entry: two of them would contradict each other.
  if ! have nvidia-ctk; then
    if ! grep -rqs --exclude=nvidia-container-toolkit.list '^[^#]*nvidia.github.io/libnvidia-container' /etc/apt/sources.list /etc/apt/sources.list.d; then
      curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
        | sudo gpg --dearmor --yes -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
      curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
        | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
        | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null
    fi
    apt_get update
  fi
  apt_get install -y nvidia-container-toolkit  # also brings an older one up to date
  toolkit="$(dpkg-query -W -f='${Version}' nvidia-container-toolkit)"
  # Older toolkits have public container-escape bugs that a stranger's image alone can trigger.
  dpkg --compare-versions "$toolkit" ge "$MIN_TOOLKIT" || fail "NVIDIA Container Toolkit $toolkit is too old; $MIN_TOOLKIT or newer is required"
  sudo nvidia-ctk runtime configure --runtime=docker >/dev/null
  sudo systemctl restart docker
  note "toolkit $toolkit"
  note "trying the card in a container (the first time this downloads a small image)"
  gpu_in_container "inside a container" "Docker cannot pass the GPU through; check the driver and the toolkit" "$CUDA_TEST_IMAGE" nvidia-smi -L
fi

step "Node.js"
node_ok() { have node && node -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>24||(a===24&&b>=13)||(a===22&&b>=22)?0:1)'; }
if ! node_ok; then
  sudo install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | sudo gpg --dearmor --yes -o /etc/apt/keyrings/nodesource.gpg
  echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_22.x nodistro main" \
    | sudo tee /etc/apt/sources.list.d/nodesource.list >/dev/null
  apt_get update
  apt_get install -y nodejs
fi
node_ok || fail "Node.js $(node -v 2>/dev/null) is too old; Grid needs 22.22+ or 24.13+"
note "Node.js $(node -v)"

step "cloudflared"
if ! have cloudflared; then
  sudo mkdir -p --mode=0755 /usr/share/keyrings
  curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg | sudo tee /usr/share/keyrings/cloudflare-main.gpg >/dev/null
  echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" \
    | sudo tee /etc/apt/sources.list.d/cloudflared.list >/dev/null
  apt_get update
  apt_get install -y cloudflared
fi
note "$(cloudflared --version 2>&1 | sed -n 1p)"

step "The grid user"
# The node runs as its own system user, never as the admin who runs this script. That user is in
# the docker group, which docker makes root-equivalent, so nothing else should run as it.
if ! id "$GRID_USER" >/dev/null 2>&1; then
  sudo useradd --system --home-dir "$GRID_DIR" --shell /usr/sbin/nologin "$GRID_USER"
fi
sudo usermod -aG docker "$GRID_USER"
if [ "$MAKER" = amd ]; then
  # The groups that own the cards' device files. Their numbers differ from machine to machine.
  for group in $(stat -c %G /dev/kfd "${AMD_NODE[@]}" | sort -u); do
    case "$group" in root | UNKNOWN) ;; *) sudo usermod -aG "$group" "$GRID_USER" ;; esac
  done
fi
sudo install -d -o "$GRID_USER" -g "$GRID_USER" -m 0750 "$GRID_DIR"
note "user $GRID_USER, home $GRID_DIR"

step "Grid code ($GRID_REF)"
if sudo test -d "$GRID_DIR/.git"; then
  # The code keeps coming from where it came from, unless this run names another place. A host that was set up from
  # the address Grid's code had before gets the one of today.
  from="$(as_grid git -C "$GRID_DIR" config --get remote.origin.url)"
  from="${from%/}"
  case "${from,,}" in https://github.com/grid-decentralized-compute/grid | https://github.com/grid-decentralized-compute/grid.git) from="" ;; esac
  if [ -n "${GRID_REPO:-}" ] || [ -z "$from" ]; then as_grid git -C "$GRID_DIR" remote set-url origin "$REPO_URL"; fi
  as_grid git -C "$GRID_DIR" fetch --quiet --force --prune --tags origin
else
  as_grid rm -rf "$GRID_DIR/src.tmp"
  as_grid git clone --quiet --no-checkout "$REPO_URL" "$GRID_DIR/src.tmp"
  as_grid mv "$GRID_DIR/src.tmp/.git" "$GRID_DIR/.git"  # one move, so that it is there whole or not at all
  as_grid rm -rf "$GRID_DIR/src.tmp"
fi
# The files become exactly those of the version that was fetched, whatever was here before. The hosts' settings, wallets
# and state are not part of the code, and git leaves them alone.
version=""
for ref in "refs/remotes/origin/$GRID_REF" "refs/tags/$GRID_REF"; do
  if as_grid git -C "$GRID_DIR" rev-parse --quiet --verify "$ref^{commit}" >/dev/null; then version="$ref"; break; fi
done
if [ -z "$version" ] && [[ "$GRID_REF" =~ ^[0-9a-fA-F]{7,40}$ ]]; then version="$GRID_REF"; fi
[ -n "$version" ] || fail "there is no version called $GRID_REF where the code comes from (GRID_REF)"
as_grid git -C "$GRID_DIR" reset --quiet --hard "$version"
# No dependency install scripts: a compromised package cannot run code at install time.
in_grid . env npm_config_update_notifier=false npm ci --ignore-scripts --no-audit --no-fund --loglevel=error
note "code at $GRID_DIR ($(as_grid git -C "$GRID_DIR" log -1 --format=%h))"

step "What this host works for"
# The names of networks and currencies come from the code just installed, and so does the check of the answers.
from_code() { in_grid node node --import tsx --input-type=module -e "import { DEFAULT_VIEW, marketsOn, networkBySlug, networksIn } from '@grid/shared'; const slugs = (view) => networksIn(view).map((n) => n.slug).join(); $1"; }
if [ -z "$GRID_NETWORKS" ] && [ "${#OLD[@]}" -gt 0 ]; then
  if [ "$(in_file "$(host_env "${OLD[0]}")" GRID_CHAIN_ID)" = 4663 ]; then view=live; else view=testnet; fi
  GRID_NETWORKS="$(from_code "console.log(slugs('$view'))")"
elif [ -z "$GRID_NETWORKS" ]; then
  GRID_NETWORKS="$(from_code "console.log(slugs(DEFAULT_VIEW))")"
fi
# An address for the check of the settings: the free one is not known before its tunnel runs.
some_url() { if [ "$QUICK" = 1 ]; then echo "https://quick.trycloudflare.com"; else host_url "$1"; fi; }
# What the node says about the settings so far. The key is a stand-in, the wallets come later.
check_answers() {
  in_grid node env GRID_NETWORKS="$GRID_NETWORKS" GRID_PAID_IN="$GRID_PAID_IN" GRID_PAYOUT_ADDRESS="$GRID_PAYOUT_ADDRESS" \
    GRID_RENT_IN="$GRID_RENT_IN" GRID_PRICE_PER_HOUR="$GRID_PRICE_PER_HOUR" GRID_DIRECT="$GRID_DIRECT" GRID_PUBLIC_URL="$(some_url 1)" \
    GRID_SWARM_MIN_PRICE="$GRID_SWARM_MIN_PRICE" GRID_SWARM_MIN_PRICE_USD="$GRID_SWARM_MIN_PRICE_USD" \
    GRID_PRIVATE_KEY="0x$(printf '1%.0s' {1..64})" node --import tsx src/index.ts --check 2>&1
}
ask() { # $1 = setting, $2 = question; asks again until the node accepts the answer
  local answer why
  while true; do
    read -r -p "   $2 " answer || answer=""
    if [ "$1" = GRID_PAID_IN ]; then answer="$(tidy "$answer")"; fi
    printf -v "$1" '%s' "${answer//[[:space:]]/}"
    if why="$(check_answers)"; then return; fi
    note "$why"
  done
}
code=0
why="$(check_answers)" || code=$?
if [ "$code" = 3 ]; then
  note "$why. This installs the host; run it again once Grid is there, and it starts"
elif [ "$code" != 0 ]; then
  fail "$why"
elif [ "${#KEPT[@]}" = 0 ] && [ -t 0 ]; then
  if [ "$ASK_PAID_IN" = 1 ]; then
    note "Renters choose what they pay with:"
    from_code "for (const slug of '$GRID_NETWORKS'.split(',')) { const n = networkBySlug(slug); console.log('     ' + n.label.padEnd(17) + marketsOn(n.chainId).map((m) => m.currency).join(', ')); }"
    note "This host takes only the work that is paid in a currency you name here, so fewer of them mean less work."
    ask GRID_PAID_IN "What do you want to be paid in? Names with commas in between, or Enter for all of them:"
  fi
  if [ "$ASK_PAYOUT" = 1 ]; then
    note "What the host earns can be sent to a wallet of yours, once a day. Copy its address with the capital letters"
    note "it is shown with: they give away a typing mistake. Without one, earnings wait in the markets until you"
    note "withdraw them with the host's own wallet."
    ask GRID_PAYOUT_ADDRESS "Which address do the earnings go to? Enter for none:"
  fi
  works="$(check_answers)"
  if [ "$GRID_DIRECT" = 1 ]; then
    # "for rent as a whole: base-eth, 0.0005 ETH an hour"
    usual="$(sed -n 's/^for rent as a whole: [^,]*, \(.*\) an hour$/\1/p' <<<"$works")"
    if [ -z "$GRID_PRICE_PER_HOUR" ] && [ -n "$usual" ]; then ask GRID_PRICE_PER_HOUR "What does the whole machine cost per hour, in ${usual##* }? Enter for ${usual% *}:"; fi
  else
    works="$(sed -n 's/^swarm work: //p' <<<"$works")"
    note "Whoever posts a job sets its price, and this host takes the jobs that pay more than their gas costs. You can ask for more."
    if [ -z "$GRID_SWARM_MIN_PRICE" ] && [[ "$works" == *-eth* ]]; then
      ask GRID_SWARM_MIN_PRICE "The least you take for one task in ETH, for example 0.00001? Enter for no limit:"
    fi
    if [ -z "$GRID_SWARM_MIN_PRICE_USD" ] && [[ "$works" == *usd* ]]; then
      ask GRID_SWARM_MIN_PRICE_USD "The least you take for one task in dollars, for example 0.02? Enter for no limit:"
    fi
  fi
fi
note "networks: $GRID_NETWORKS"
note "paid in: ${GRID_PAID_IN:-every currency there}"
note "earnings: ${GRID_PAYOUT_ADDRESS:-wait in the markets}"

step "Rental image"
if [ "$MAKER" = nvidia ]; then
  note "the first time this downloads the software for the card, about 4.6 GB. It takes some minutes and happens once"
  sudo docker build -q -t grid-rental "$GRID_DIR/node/rental-image" >/dev/null
  gpu_in_container "renters will see" "the GPU does not work inside the rental image" --entrypoint nvidia-smi grid-rental -L
else
  note "the first time this downloads AMD's compute software, which takes a few minutes"
  sudo docker build -q -t grid-rental-amd "$GRID_DIR/node/rental-image-amd" >/dev/null
  # Every card that gets a host does a small sum in a container that is given this card and no other. The container is
  # locked down like a swarm task and not root, so what works here works for every job. In a rig a card that fails is
  # left out, and the hosts share the others out again.
  apart=1 tried=" "
  while true; do
    if [ "$PER_GPU" = 1 ]; then offered=("${CARD[@]}"); else offered=("${CARDS[@]}"); fi
    card=""
    for one in "${offered[@]}"; do if [[ "$tried" != *" $one "* ]]; then card="$one"; break; fi; done
    if [ -z "$card" ]; then break; fi
    tried="$tried$card "
    keep_apart "$card" || apart=0
    flags=(--device /dev/kfd --device "${AMD_NODE[$card]}")
    for group in $(stat -c %g /dev/kfd "${AMD_NODE[$card]}" | sort -u); do flags+=(--group-add "$group"); done
    flags+=(--network none --cap-drop ALL --security-opt no-new-privileges --user 1000:1000 --entrypoint gpu-check)
    if ! seen="$(sudo docker run --rm "${flags[@]}" grid-rental-amd | awk '{ print $1 }' | paste -sd' ' -)"; then
      why="the ${AMD_NAME[$card]} ($card) could not do a small sum in a container. Reboot and run this again"
      on_the_list "${AMD_NAME[$card]}" || why="$why; if it stays like this, AMD's compute software does not support this card"
      if [ "$PER_GPU" = 0 ] || [ "${#CARDS[@]}" = 1 ]; then fail "$why"; fi
      note "left out: $why"
      AMD_WHY[$card]="$why"
      mapfile -t CARDS < <(printf '%s\n' "${CARDS[@]}" | grep -vxF "$card")
      plan_hosts "$MOST"
      HOSTS="${NUMBERS[-1]}"
      continue
    fi
    [ "$seen" = "$card" ] || fail "a container that was given only the ${AMD_NAME[$card]} ($card) sees ${seen:-no card}. Reboot and run this again"
    note "renters will see: ${AMD_NAME[$card]} ($card)"
  done
  if [ "$apart" = 0 ]; then note "the programs on a card are not kept fully apart here (AMD-SB-6010). That takes Linux 6.12 or newer and the newest firmware (linux-firmware)"; fi
fi

step "Renter network and firewall"
# Renters' containers get their own bridge with no container-to-container traffic, and rules that
# drop anything they send to private networks (the LAN, the router, cloud metadata) or to this
# machine itself. Inbound SSH to their container still works through docker's port mapping.
sudo docker network inspect grid-rental >/dev/null 2>&1 || sudo docker network create \
  --opt com.docker.network.bridge.name=grid0 \
  --opt com.docker.network.bridge.enable_icc=false \
  grid-rental >/dev/null
sudo tee /usr/local/sbin/grid-firewall >/dev/null <<'FW'
#!/bin/sh
# Keeps containers on the grid0 bridge (renters) away from private networks and from this host.
set -e
add() { iptables -C "$@" 2>/dev/null || iptables -I "$@"; }
add6() { ip6tables -C "$@" 2>/dev/null || ip6tables -I "$@"; }
for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10; do
  add DOCKER-USER -i grid0 -d "$net" -j DROP
done
add DOCKER-USER -i grid0 -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
add INPUT -i grid0 -j DROP
add6 INPUT -i grid0 -j DROP 2>/dev/null || true
for net in fc00::/7 fe80::/10; do add6 FORWARD -i grid0 -d "$net" -j DROP 2>/dev/null || true; done
FW
sudo chmod 755 /usr/local/sbin/grid-firewall
sudo tee /etc/systemd/system/grid-firewall.service >/dev/null <<'UNIT'
[Unit]
Description=Grid: keep renters' containers off the LAN and this host
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/grid-firewall
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT
sudo systemctl daemon-reload
sudo systemctl enable --now grid-firewall >/dev/null
note "network grid-rental (bridge grid0) with LAN and host access blocked"

step "Node settings"
PUBLIC_IP="${PUBLIC_IP:-$(curl -4 -fsS https://www.cloudflare.com/cdn-cgi/trace | sed -n 's/^ip=//p' || true)}"
if [ "$GRID_DIRECT" = 1 ]; then
  [[ "$PUBLIC_IP" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || fail "could not detect the public IPv4 address; set PUBLIC_IP and run again"
fi
# Wallets prepared in advance: one key per line, host n takes line n.
KEYS=()
if [ -n "$GRID_KEYS_FILE" ]; then
  mapfile -t KEYS < <(tr -d ' \t\r' < "$GRID_KEYS_FILE" | grep -v '^$' || true)
  [ "${#KEYS[@]}" -ge "$HOSTS" ] || fail "GRID_KEYS_FILE holds ${#KEYS[@]} key(s) but $HOSTS host(s) need one each"
  for k in "${KEYS[@]:0:$HOSTS}"; do
    [[ "$k" =~ ^0x[0-9a-fA-F]{64}$ ]] || fail "GRID_KEYS_FILE: every line must be a private key, 0x and 64 hex characters"
  done
fi
if [ "$PER_GPU" = 1 ]; then
  # A single-host node/.env would be read by every per-GPU host as well, and it holds a wallet.
  sudo test ! -f "$GRID_DIR/node/.env" || fail "this machine is already set up as one host. Move $GRID_DIR/node/.env away (it holds that host's wallet) and stop grid-node before splitting it into one host per GPU"
  sudo install -d -o "$GRID_USER" -g "$GRID_USER" -m 0700 "$GRID_DIR/node/hosts"
fi

# The first lines of a settings file: the networks and the money.
write_money() {
  echo "# Written by scripts/host-setup.sh. Keep this file private: it holds the key of the host's wallet. Back it"
  echo "# up somewhere safe."
  echo "GRID_NETWORKS=$GRID_NETWORKS"
  echo "# What the host is paid in. Without this setting: every currency of its networks."
  if [ -n "$GRID_PAID_IN" ]; then echo "GRID_PAID_IN=$GRID_PAID_IN"; else echo "# GRID_PAID_IN=eth"; fi
  echo "# A wallet of yours that earnings are sent to. Without this setting they wait in the markets."
  if [ -n "$GRID_PAYOUT_ADDRESS" ]; then echo "GRID_PAYOUT_ADDRESS=$GRID_PAYOUT_ADDRESS"; else echo "# GRID_PAYOUT_ADDRESS=0x..."; fi
  if [ -n "$GRID_RENT_IN" ]; then echo "GRID_RENT_IN=$GRID_RENT_IN"; fi
  if [ -n "$GRID_PRICE_PER_HOUR" ]; then echo "GRID_PRICE_PER_HOUR=$GRID_PRICE_PER_HOUR"; fi
  if [ -n "$GRID_SWARM_MIN_PRICE" ]; then echo "GRID_SWARM_MIN_PRICE=$GRID_SWARM_MIN_PRICE"; fi
  if [ -n "$GRID_SWARM_MIN_PRICE_USD" ]; then echo "GRID_SWARM_MIN_PRICE_USD=$GRID_SWARM_MIN_PRICE_USD"; fi
}
# The lines that say what host $1 offers: the whole machine as well, or shared jobs only.
write_offer() {
  if [ "$GRID_DIRECT" = 1 ]; then
    cat <<EOF

# SSH and peer-to-peer traffic come straight to this network's public IP (the tunnel carries
# neither), on ports the router forwards here.
GRID_SSH_HOST=$PUBLIC_IP
GRID_SSH_PORT=$((2221 + $1))
GRID_P2P_ANNOUNCE=/ip4/$PUBLIC_IP/tcp/$((4000 + $1))
EOF
    # One relay per machine is enough. Others rely on a relay's address, so it has to be one that stays.
    if [ "$1" = 1 ] && [ "$QUICK" = 0 ]; then echo "GRID_RELAY=1"; fi
  else
    cat <<EOF

# Swarm work only: no SSH rentals, so nothing needs forwarding on the router.
GRID_DIRECT=0
GRID_P2P_ANNOUNCE=none
EOF
  fi
}
# Writes standard input to a settings file, whole or not at all.
as_file() { sudo -u "$GRID_USER" bash -c "umask 077; cat > '$1.new' && mv '$1.new' '$1'"; }

# Moves host $1 from Grid's earlier contracts to the new ones: networks go by name, what pointed at the old
# contracts goes, and everything else its owner has set stays.
move_host() {
  # The settings of the earlier contracts: the chain by its number, its RPC address, and an address for each contract.
  local f rest old_rpc slug=testnet currency="${GRID_PAID_IN%%,*}" drop="CHAIN_ID|RPC_URL|(MARKET|S[A-Z]{4})_ADDRESS"
  f="$(host_env "$1")"
  if [ "$(in_file "$f" GRID_CHAIN_ID)" = 4663 ]; then slug=robinhood; fi
  # The machine is offered in the currency of GRID_RENT_IN, or in the first one the host is paid in. Its old
  # price was in ETH, and the same number of dollars would be next to nothing.
  if [ -n "$GRID_RENT_IN" ]; then currency="${GRID_RENT_IN##*-}"; fi
  if [ -n "$GRID_PRICE_PER_HOUR" ] || [ "${currency:-eth}" != eth ]; then
    drop="$drop|PRICE_PER_HOUR|PRICE_FLOOR"
    note "host $1: the whole machine cost $(in_file "$f" GRID_PRICE_PER_HOUR) ETH an hour, and is now offered at ${GRID_PRICE_PER_HOUR:-0.50} in ${currency:-eth} (GRID_PRICE_PER_HOUR)"
  fi
  old_rpc="$(in_file "$f" GRID_RPC_URL)"
  case "$old_rpc" in
    https://rpc.testnet.chain.robinhood.com|https://rpc.mainnet.chain.robinhood.com) old_rpc="" ;;  # public ones, which the node knows
  esac
  if [[ ",$GRID_NETWORKS," != *",$slug,"* ]]; then old_rpc=""; fi
  rest="$(sudo sed -E "/^# Written by scripts\/host-setup/d; /^# host wallet's key, and/d; /^GRID_($drop)=/d" "$f")"
  as_grid cp -p "$f" "$f.before-move"
  {
    write_money
    if [ -n "$old_rpc" ]; then echo "GRID_RPC_URL_${slug^^}=$old_rpc"; fi
    printf '%s\n' "$rest"
  } | as_file "$f"
  note "host $1: moved to the new contracts. The file as it was is $f.before-move; it holds the wallet's key as well"
  note "host $1: what it earned on the earlier contracts stays there for its wallet to withdraw"
}

# The card of a new host $1. AMD cards are given out already. Of NVIDIA cards it gets the one with its number, or the first
# free one if another host has that card.
card_for() {
  local n card taken=" "
  if [ "$MAKER" = amd ]; then printf '%s' "${CARD[$1]}"; return; fi
  for n in $(seq 1 "${#CARDS[@]}"); do
    if [ "$n" != "$1" ] && sudo test -f "$(host_env "$n")"; then taken="$taken$(card_of "$(host_env "$n")") "; fi
  done
  for card in "${CARDS[$(($1 - 1))]}" "${CARDS[@]}"; do
    if [[ "$taken" != *" $card "* ]]; then printf '%s' "$card"; return; fi
  done
}

HOST_ADDRESSES=()
for n in "${NUMBERS[@]}"; do
  ENV_FILE="$(host_env "$n")"
  if [ -n "${OFF[$n]:-}" ]; then
    note "host $n stays off: ${OFF[$n]}"
    # Its service waits and starts by itself once its card is back. Only a card that another host offers must not go out twice.
    if [[ " ${CARD[*]} " == *" $(card_of "$ENV_FILE") "* ]]; then sudo systemctl disable --now "grid-node@$n" >/dev/null 2>&1 || true; fi
    continue
  fi
  if [[ " ${OLD[*]} " == *" $n "* ]]; then
    move_host "$n"
  elif sudo test -f "$ENV_FILE"; then
    note "host $n: keeping the existing $ENV_FILE"
    for name in "${MONEY[@]}"; do
      if [ -n "${GIVEN[$name]}" ] && [ -z "$(in_file "$ENV_FILE" "$name")" ]; then
        printf '%s=%s\n' "$name" "${GIVEN[$name]}" | as_grid tee -a "$ENV_FILE" >/dev/null
        note "host $n: added $name=${GIVEN[$name]}"
      fi
    done
    if [ "$PER_GPU" = 0 ] && [ "$QUICK" = 0 ] && [ -z "$(in_file "$ENV_FILE" GRID_PUBLIC_URL)" ]; then
      { sudo sed '/^# There is no GRID_PUBLIC_URL here:/d; /^# the node gets the one of the moment from/d' "$ENV_FILE"; echo; echo "GRID_PUBLIC_URL=$(host_url "$n")"; } | as_file "$ENV_FILE"
      note "host $n: has the address $(host_url "$n") from now on, in place of the free one"
    fi
    offers="$(in_file "$ENV_FILE" GRID_DIRECT)"
    if [ "$PER_GPU" = 0 ] && [ -n "$DIRECT_GIVEN" ] && [ "$DIRECT_GIVEN" != "${offers:-1}" ]; then
      {
        sudo sed -E '/^# SSH and peer-to-peer traffic come/d; /^# neither\), on ports the router/d; /^# Swarm work only: no SSH/d; /^GRID_(DIRECT|SSH_HOST|SSH_PORT|P2P_ANNOUNCE|RELAY)=/d' "$ENV_FILE"
        if [ "$GRID_DIRECT" = 1 ] && [ -n "$GRID_PRICE_PER_HOUR" ] && [ -z "$(in_file "$ENV_FILE" GRID_PRICE_PER_HOUR)" ]; then echo "GRID_PRICE_PER_HOUR=$GRID_PRICE_PER_HOUR"; fi
        write_offer "$n"
      } | as_file "$ENV_FILE"
      if [ "$GRID_DIRECT" = 1 ]; then note "host $n: the whole machine is for rent as well from now on"; else note "host $n: takes shared jobs only from now on"; fi
    fi
    # The address of an AMD card changes when cards are moved to other slots.
    card="$(card_of "$ENV_FILE")"
    if [ "$MAKER" = amd ] && [[ "$card" =~ $ADDRESS ]] && [ "$card" != "${CARD[$n]}" ]; then
      new="${CARD[$n]}"
      sudo sed "s/^GRID_GPU=.*/GRID_GPU=$new/" "$ENV_FILE" | as_file "$ENV_FILE"
      if [[ " ${CARDS[*]} " == *" $card "* ]]; then why="another host has the card at $card"; else why="there is no AMD card at $card any more"; fi
      note "host $n: $why, so it takes the ${AMD_NAME[$new]} at $new (GRID_GPU)"
    fi
  else
    key="${KEYS[$((n - 1))]:-}"
    if [ -z "$key" ] && [ "$PER_GPU" = 0 ]; then key="${GRID_PRIVATE_KEY:-}"; fi
    if [ -z "$key" ]; then
      key="$(in_grid node node --input-type=module -e 'import { generatePrivateKey } from "viem/accounts"; console.log(generatePrivateKey())')"
    fi
    {
      write_money
      echo "GRID_PRIVATE_KEY=$key"
      echo "GRID_NAME=\"$(host_name "$n")\""
      echo
      echo "# The API is reached only through the local Cloudflare tunnel, so it listens on loopback."
      if [ "$QUICK" = 1 ]; then
        echo "# There is no GRID_PUBLIC_URL here: the free address of this machine is another one after every start of its tunnel, and"
        echo "# the node gets the one of the moment from $QUICK_TOOL when it starts."
      else
        echo "GRID_PUBLIC_URL=$(host_url "$n")"
      fi
      cat <<EOF
GRID_PORT=$((7776 + n))
GRID_BIND=127.0.0.1
GRID_DOCKER_IMAGE=$RENTAL_IMAGE
GRID_P2P_PORT=$((4000 + n))
EOF
      if [ "$MAKER" = amd ]; then echo "GRID_GPU_MAKER=amd"; fi
      # Beside other AMD cards that it does not offer, one host has to know which is its own.
      if [ "$MAKER" = amd ] && [ "$PER_GPU" = 0 ] && [ "${#CARDS[@]}" = 1 ] && [ "${#AMD_FOUND[@]}" -gt 1 ]; then echo "GRID_GPU=${CARDS[0]}"; fi
      if [ "$PER_GPU" = 1 ]; then
        cat <<EOF

# One of $HOSTS hosts on this machine: this one owns a single GPU, takes its part of the memory and
# CPU, and keeps its own state.
GRID_GPU=$(card_for "$n")
GRID_SHARE=$HOSTS
GRID_STATE_DIR=$GRID_DIR/node/.grid-$n
EOF
      fi
      write_offer "$n"
    } | as_file "$ENV_FILE"
    unset key
    note "host $n: wrote $ENV_FILE"
  fi
  address="$(in_grid node node --env-file="$ENV_FILE" --input-type=module -e 'import { privateKeyToAccount } from "viem/accounts"; console.log(privateKeyToAccount(process.env.GRID_PRIVATE_KEY).address)')"
  HOST_ADDRESSES[$n]="$address"
  if [ "$QUICK" = 1 ]; then note "host $n: wallet $address"; else note "host $n: wallet $address, $(host_url "$n")"; fi
done
# The file goes only when every key in it is in a host's settings: a host that was set up before keeps its own wallet,
# and a line that no host took may be the only copy of that key.
if [ -n "$GRID_KEYS_FILE" ]; then
  unused=0
  for key in "${KEYS[@]}"; do
    held=0
    for n in "${NUMBERS[@]}"; do
      ENV_FILE="$(host_env "$n")"
      if sudo test -f "$ENV_FILE" && [ "$(in_file "$ENV_FILE" GRID_PRIVATE_KEY)" = "$key" ]; then held=1; fi
    done
    if [ "$held" = 0 ]; then unused=$((unused + 1)); fi
  done
  unset key
  if [ "$unused" = 0 ]; then
    shred -u "$GRID_KEYS_FILE" 2>/dev/null || rm -f "$GRID_KEYS_FILE"
    note "removed $GRID_KEYS_FILE: the keys now live only in the hosts' settings files"
  else
    note "kept $GRID_KEYS_FILE: $unused of its ${#KEYS[@]} key(s) are in no host's settings, so this file may hold the only copy."
    note "Put the keys you still need in a safe place, then delete it: shred -u $GRID_KEYS_FILE"
  fi
fi
unset KEYS
# "2222" for one host, "2222-2227" for six.
ports() { if [ "$HOSTS" -gt 1 ]; then printf '%s-%s' "$(($1 + 1))" "$(($1 + HOSTS))"; else printf '%s' "$(($1 + 1))"; fi; }
if [ "$GRID_DIRECT" = 1 ]; then
  note "Renters log in at the public IP address of this network, $PUBLIC_IP, on port $(ports 2221). The host publishes that address"
  note "in its listing on the chain, where it stays readable. GRID_DIRECT=0 takes shared jobs only and publishes no IP address."
fi

step "Host firewall"
if [ "$GRID_DIRECT" != 1 ]; then
  note "swarm only: no inbound ports are opened"
elif have ufw && sudo ufw status | grep "Status: active" >/dev/null; then
  for n in "${ON[@]}"; do
    sudo ufw allow "$((2221 + n))/tcp" >/dev/null && sudo ufw allow "$((4000 + n))/tcp" >/dev/null
  done
  note "ufw: opened TCP $(ports 2221) and $(ports 4000) (the API stays on loopback)"
else
  note "ufw is off; the router still needs TCP $(ports 2221) and $(ports 4000) forwarded here"
fi

if [ "$QUICK" = 1 ]; then
  step "A free https address"
  # Cloudflare's quick tunnel: no account, no domain, and an address that lasts as long as the tunnel runs. Three parts:
  # grid-tunnel keeps the tunnel up, grid-node starts with the address it has then, and grid-address starts the node again
  # when there is another one, so that the chain has the right one.
  put() { # $1 = file, standard input = its text; true when that changed the file
    local text; text="$(cat)"
    if [ "$(sudo cat "$1" 2>/dev/null)" = "$text" ]; then return 1; fi
    printf '%s\n' "$text" | sudo tee "$1" >/dev/null
  }
  put "$QUICK_TOOL" <<'QT' || true
#!/bin/sh
# Written by Grid's host-setup.sh: the free Cloudflare address of this machine.
#   grid-quick address      prints it
#   grid-quick tunnel <cloudflared ...>   keeps the tunnel up, and waits before asking again (service grid-tunnel)
#   grid-quick run <node>   waits for it and starts the node with it (service grid-node)
#   grid-quick watch        starts the node again when it has changed (service grid-address)
tunnel=http://127.0.0.1:7770
node=http://127.0.0.1:7777
used=/run/grid/address
# The address, once the tunnel is connected; nothing before that.
address() {
  curl -fsS -m 5 "$tunnel/ready" >/dev/null 2>&1 || return 1
  curl -fsS -m 5 "$tunnel/quicktunnel" 2>/dev/null | sed -n 's/.*"hostname": *"\([a-z0-9-]*[.]trycloudflare[.]com\)".*/https:\/\/\1/p' | grep .
}
case "${1:-}" in
  address) address ;;
  tunnel)
    # Cloudflare gives one network only so many free addresses in a while, and answers "429 Too Many Requests" after
    # that. Asking again at once only makes the wait longer. So a tunnel that ended before it had held for ten minutes
    # waits before the next one, longer each time, up to a quarter of an hour.
    shift
    count="${RUNTIME_DIRECTORY:-/run/grid-tunnel}/ended-early"
    tries="$(cat "$count" 2>/dev/null)"; tries="${tries:-0}"
    began="$(date +%s)"
    "$@"
    code=$?
    if [ $(( $(date +%s) - began )) -ge 600 ]; then tries=0; else tries=$((tries + 1)); fi
    echo "$tries" > "$count" 2>/dev/null
    case "$tries" in 0) wait=0 ;; 1) wait=30 ;; 2) wait=60 ;; 3) wait=120 ;; 4) wait=300 ;; 5) wait=600 ;; *) wait=900 ;; esac
    if [ "$wait" -gt 0 ]; then
      echo "the tunnel ended early (time $tries in a row): asking Cloudflare for an address again in $wait seconds"
      sleep "$wait"
    fi
    exit "$code" ;;
  run)
    shift
    if ! GRID_PUBLIC_URL="$(address)"; then
      echo "waiting for the tunnel to get its address"
      waited=0
      until GRID_PUBLIC_URL="$(address)"; do
        sleep 3
        waited=$((waited + 3))
        if [ "$waited" = 180 ]; then
          echo "still no address. Cloudflare refuses a network for a while when many free addresses were asked for from it"
          echo "(journalctl -u grid-tunnel shows it); the tunnel keeps asking. A domain of your own never waits: GRID_PUBLIC_URL"
        fi
      done
    fi
    export GRID_PUBLIC_URL
    echo "this machine is reached at $GRID_PUBLIC_URL"
    echo "$GRID_PUBLIC_URL" > "$used"
    exec "$@" ;;
  watch)
    bad=0      # minutes in a row in which the tunnel did not work
    worked=""  # the last address that was reached from here. Some networks block these names: that is no reason for a new one
    while sleep 60; do
      now="$(address)" || now=""
      has="$(cat "$used" 2>/dev/null)"
      # No file: the node does not run, and takes the address of the moment when it starts.
      if [ -n "$now" ] && [ -n "$has" ] && [ "$now" != "$has" ]; then
        echo "the address is $now now: starting the node again, which puts it on the chain"
        systemctl restart grid-node
        bad=0
        continue
      fi
      if [ -n "$now" ] && curl -fsS -m 20 "$now/health" >/dev/null 2>&1; then worked="$now" bad=0; continue; fi
      if [ -n "$now" ]; then
        # Not the tunnel's fault: the node is not up, or this address never answered from here.
        if [ "$now" != "$worked" ] || ! curl -fsS -m 5 "$node/health" >/dev/null 2>&1; then bad=0; continue; fi
      fi
      # Nor is it when the internet is gone.
      curl -fsS -m 10 https://www.cloudflare.com/cdn-cgi/trace >/dev/null 2>&1 || { bad=0; continue; }
      # And while the tunnel waits before it asks Cloudflare again, starting it would only ask sooner.
      pgrep -x cloudflared >/dev/null 2>&1 || { bad=0; continue; }
      bad=$((bad + 1))
      if [ "$bad" -ge 5 ]; then
        echo "the tunnel has not worked for $bad minutes: starting it again"
        systemctl restart grid-tunnel
        bad=0
      fi
    done ;;
  *) echo "grid-quick address | tunnel <command> | run <command> | watch" >&2; exit 2 ;;
esac
QT
  sudo chmod 755 "$QUICK_TOOL"
  # A tunnel that was set up here for something else has its settings where cloudflared looks by itself, and with those the
  # free address answers nothing. So this one is told to read a file of its own.
  sudo mkdir -p /etc/grid
  put /etc/grid/quick-tunnel.yml <<<"# Empty on purpose: the tunnel of Grid's free address takes no settings." || true
  sudo chmod 755 /etc/grid; sudo chmod 644 /etc/grid/quick-tunnel.yml
  new=0
  put /etc/systemd/system/grid-tunnel.service <<UNIT && new=1
[Unit]
Description=Grid: a free https address for this machine's node (Cloudflare quick tunnel)
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
DynamicUser=yes
ExecStart=$QUICK_TOOL tunnel $(command -v cloudflared) tunnel --config /etc/grid/quick-tunnel.yml --no-autoupdate --metrics 127.0.0.1:7770 --url http://127.0.0.1:7777
Restart=always
RestartSec=2
RuntimeDirectory=grid-tunnel
RuntimeDirectoryPreserve=yes
ProtectHome=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes

[Install]
WantedBy=multi-user.target
UNIT
  put /etc/systemd/system/grid-address.service <<UNIT || true
[Unit]
Description=Grid: starts the node again when this machine's free address has changed
After=grid-tunnel.service

[Service]
ExecStart=$QUICK_TOOL watch
Restart=always
RestartSec=30
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes

[Install]
WantedBy=multi-user.target
UNIT
  sudo systemctl daemon-reload
  sudo systemctl enable grid-tunnel grid-address >/dev/null 2>&1
  # A tunnel that runs is left alone: starting it again would change the address.
  if [ "$new" = 1 ]; then sudo systemctl restart grid-tunnel; else sudo systemctl start grid-tunnel; fi
  sudo systemctl restart grid-address
  free_url=""
  for _ in $(seq 1 20); do if free_url="$(sudo "$QUICK_TOOL" address)"; then break; fi; sleep 3; done
  if [ -n "$free_url" ]; then note "$free_url"; else note "none yet. The tunnel keeps trying, and the host starts once it has one (journalctl -u grid-tunnel)"; fi
fi

step "Node service"
# One unit for a single host; a template unit, one instance per GPU, for a rig.
write_unit() { # $1 = unit file, $2 = description, $3 = extra [Service] lines, $4 = what starts the node, if not itself
  sudo tee "$1" >/dev/null <<EOF
[Unit]
Description=$2
After=network-online.target docker.service grid-firewall.service
Wants=network-online.target
Requires=docker.service grid-firewall.service

[Service]
User=$GRID_USER
Group=$GRID_USER
SupplementaryGroups=docker
WorkingDirectory=$GRID_DIR
$3
ExecStart=${4:+$4 }$(command -v npm) run node
Restart=always
RestartSec=15
# A node that is asked to stop first hands back the work it has not done and closes its listing.
TimeoutStopSec=90
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=$GRID_DIR
RestrictSUIDSGID=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF
}
UNITS=()
if [ "$PER_GPU" = 1 ]; then
  write_unit /etc/systemd/system/grid-node@.service "Grid node, host %i" "EnvironmentFile=$GRID_DIR/node/hosts/%i.env"
  for n in "${ON[@]}"; do UNITS[$n]="grid-node@$n"; done
else
  write_unit /etc/systemd/system/grid-node.service "Grid node" "# settings: $GRID_DIR/node/.env"
  UNITS[1]="grid-node"
  if [ "$QUICK" = 1 ]; then
    write_unit /etc/systemd/system/grid-node.service "Grid node" "# settings: $GRID_DIR/node/.env"$'\n'"RuntimeDirectory=grid" "$QUICK_TOOL run"
  fi
fi
sudo systemctl daemon-reload
sudo systemctl enable "${UNITS[@]}" >/dev/null 2>&1
READY=()
GAS=""
for n in "${ON[@]}"; do
  # The node reads the settings, says what they mean and stops: 0 = right, 3 = Grid is not on these networks yet.
  code=0
  if [ "$QUICK" = 1 ]; then url="$(some_url 1)"; else url=""; fi  # empty: the one in the file
  why="$(in_grid node env ${url:+GRID_PUBLIC_URL="$url"} node --env-file="$(host_env "$n")" --import tsx src/index.ts --check 2>&1)" || code=$?
  case "$code" in
    0)
      READY+=("${UNITS[$n]}")
      GAS="$(sed -n 's/^gas: //p' <<<"$why")"
      # An AMD card goes by its slot. When two cards change places, the hosts keep their prices and get each other's card.
      card="${CARD[$n]:-}"
      if [ -n "$card" ]; then
        what="the ${AMD_NAME[$card]} ($card)"
        if [ "$PER_GPU" = 0 ] && [ "${#CARDS[@]}" -gt 1 ]; then what="${#CARDS[@]} x ${AMD_NAME[$card]}"; fi
        note "host $n offers $what, $(grep '^for rent' <<<"$why")"
      fi
      ;;
    3) note "host $n is installed but not started: $why. Run this again (GRID_REF=main) once it is, and it starts" ;;
    *) fail "the settings of host $n are not right. Change $(host_env "$n") and run this again: $why" ;;
  esac
done
if [ "${#READY[@]}" -gt 0 ]; then
  sudo systemctl restart "${READY[@]}"
  note "running: ${READY[*]}"
  note "logs: journalctl -u '${READY[0]%%@*}*' -f"
fi

if [ "$QUICK" = 0 ]; then
  step "Tunnel"
  if sudo test -f /etc/systemd/system/grid-tunnel.service; then
    sudo systemctl disable --now grid-address grid-tunnel >/dev/null 2>&1 || true
    sudo rm -f /etc/systemd/system/grid-address.service /etc/systemd/system/grid-tunnel.service
    sudo systemctl daemon-reload
    note "the free address is switched off"
  fi
  # One tunnel carries every host: each address goes to that host's API port on loopback.
  ingress() {
    for n in "${NUMBERS[@]}"; do
      local url; url="$(host_url "$n")"
      printf '  - hostname: %s\n    service: http://127.0.0.1:%s\n' "${url#https://}" "$((7776 + n))"
    done
    printf '  - service: http_status:404\n'
  }
  all_routed() {
    sudo test -f /etc/cloudflared/config.yml || return 1
    for n in "${NUMBERS[@]}"; do
      local url; url="$(host_url "$n")"
      sudo grep -q "hostname: ${url#https://}\$" /etc/cloudflared/config.yml || return 1
    done
  }
  start_tunnel() { # $1 = tunnel id
    { printf 'tunnel: %s\ncredentials-file: /etc/cloudflared/%s.json\ningress:\n' "$1" "$1"; ingress; } | sudo tee /etc/cloudflared/config.yml >/dev/null
    if systemctl cat cloudflared.service >/dev/null 2>&1; then
      sudo systemctl restart cloudflared
    else
      sudo cloudflared service install >/dev/null
    fi
  }
  if all_routed; then
    note "already set up"
  elif [ -n "$GRID_TUNNEL_CREDENTIALS" ]; then
    # A tunnel made on another computer: this machine gets the tunnel's own credentials and nothing else.
    TUNNEL_ID="$(sed -n 's/.*"TunnelID" *: *"\([0-9a-fA-F-]\{36\}\)".*/\1/p' "$GRID_TUNNEL_CREDENTIALS" | sed -n 1p)"
    [ -n "$TUNNEL_ID" ] || fail "$GRID_TUNNEL_CREDENTIALS is not a tunnel credentials file (no TunnelID in it)"
    sudo mkdir -p /etc/cloudflared
    sudo install -m 600 "$GRID_TUNNEL_CREDENTIALS" "/etc/cloudflared/$TUNNEL_ID.json"
    start_tunnel "$TUNNEL_ID"
    shred -u "$GRID_TUNNEL_CREDENTIALS" 2>/dev/null || rm -f "$GRID_TUNNEL_CREDENTIALS"
    note "tunnel $TUNNEL_ID serves ${#NUMBERS[@]} address(es); its DNS records were made where the tunnel was created"
  elif [ ! -f "$HOME/.cloudflared/cert.pem" ]; then
    note "not set up yet. Either create the tunnel on your own computer and pass GRID_TUNNEL_CREDENTIALS,"
    note "or run here:  cloudflared tunnel login"
    note "open the link it prints, pick the zone for $(host_url 1), then run this script again."
  else
    cloudflared tunnel list 2>/dev/null | grep -w "$GRID_TUNNEL_NAME" >/dev/null || cloudflared tunnel create "$GRID_TUNNEL_NAME" >/dev/null
    TUNNEL_ID="$(cloudflared tunnel list 2>/dev/null | awk -v n="$GRID_TUNNEL_NAME" '$2 == n { print $1 }')"
    [ -n "$TUNNEL_ID" ] || fail "could not create the tunnel"
    for n in "${NUMBERS[@]}"; do
      url="$(host_url "$n")"
      cloudflared tunnel route dns "$GRID_TUNNEL_NAME" "${url#https://}" >/dev/null \
        || note "the DNS record for ${url#https://} exists already or could not be created; check it in Cloudflare"
    done
    sudo mkdir -p /etc/cloudflared
    # After a reinstall the tunnel exists but its credentials file is only on the machine that made it.
    [ -f "$HOME/.cloudflared/$TUNNEL_ID.json" ] || fail "tunnel $GRID_TUNNEL_NAME exists but its credentials file is not here; delete the tunnel in Cloudflare or pick another GRID_TUNNEL_NAME"
    sudo install -m 600 "$HOME/.cloudflared/$TUNNEL_ID.json" "/etc/cloudflared/$TUNNEL_ID.json"
    start_tunnel "$TUNNEL_ID"
    # The login certificate can edit every DNS record in the zone; this machine runs strangers'
    # code, so it does not keep it. The tunnel only needs its own credentials file.
    rm -f "$HOME/.cloudflared/cert.pem" "$HOME/.cloudflared/$TUNNEL_ID.json"
    note "tunnel $GRID_TUNNEL_NAME serves ${#NUMBERS[@]} address(es) (zone certificate removed)"
  fi
fi

step "Done"
note "What is left for you: send ETH for gas to the wallet of each host, ${GAS:-a little on each of its networks}."
for n in "${ON[@]}"; do note "  host $n  ${HOST_ADDRESSES[$n]}"; done
if [[ "$GAS" == *" and "* ]]; then note "One of them is enough to start. The machine works on every network where it has some."; fi
note "This is not a fee: it stays in the host's own wallet and pays the network fees for listing the machine and taking tasks."
# The guide is about the two live networks; test ETH comes from a faucet.
if [[ "$GAS" == *Base* || "$GAS" == *"Robinhood Chain"* ]]; then
  note "On these networks a transfer usually costs a fraction of a cent. Choose the network when you send or withdraw it:"
  note "ETH sent on Ethereum's main network to the same address does not arrive here."
  note "How to get ETH there: https://grid-compute.gitbook.io/docs/guides/get-eth"
fi
note "Until it is there the host waits, and it starts working by itself a minute or so after it has arrived."
note "Nothing has to be run again."
if [ "$QUICK" = 1 ]; then
  note ""
  if [ -n "$free_url" ]; then note "This machine is reached at $free_url"; fi
  note "The address is free and needs no account. It is another one after every restart, and the host puts the new one on the"
  note "chain by itself. One that stays needs a domain at Cloudflare: GRID_PUBLIC_URL=https://node1.example.com bash host-setup.sh"
fi
if [ "$GRID_DIRECT" = 1 ]; then
  note "To rent out the whole machine, forward TCP $(ports 2221) and $(ports 4000) on the router to it."
  note "These hosts run strangers' swarm jobs between rentals, in locked-down containers. GRID_SWARM=0 in a host's settings turns that off."
else
  note "It runs strangers' jobs in locked-down containers without internet access (unless GRID_SWARM_NETWORK=1 is set). Nothing"
  note "has to be forwarded on the router."
  if [ "$PER_GPU" = 0 ]; then
    note "To rent out the whole machine as well, forward TCP 2222 and 4001 to it and run this again: GRID_DIRECT=1 bash host-setup.sh"
    note "Its listing on the chain then shows this network's public IP address, for good."
  fi
fi
for n in "${ON[@]}"; do
  if [ "$(in_file "$(host_env "$n")" GRID_RELAY)" = 1 ]; then
    note "Host $n also passes on requests for hosts that have no address of their own. GRID_RELAY=0 in its settings turns that off."
  fi
done
note "Jobs are open to every host, so it needs to sign up nowhere. GRID_SWARM_OPEN=0 leaves it only the jobs for the hosts on Grid's list."
if [ "$MAKER" = nvidia ] && [ ! -e /dev/dxg ]; then  # inside Windows the driver belongs to Windows
  note "When Ubuntu updates the NVIDIA driver by itself, the card needs a restart of the machine before it works again."
  note "The host then says so in its log (journalctl -u ${UNITS[${ON[0]}]}) and takes up its work again after: sudo reboot"
fi
note "The key of its wallet is in $(host_env "${ON[0]}"). Keep a copy of it in a safe place: sudo cat shows it."
if [ "$MAKER" = amd ]; then note "A job that needs a graphics card is made for the cards of one maker. This machine takes the ones for AMD cards, and jobs that need no card."; fi
for n in "${NUMBERS[@]}"; do if [ -n "${OFF[$n]:-}" ]; then note "Host $n stays off for now: ${OFF[$n]%%. *}."; fi; done
if [ "$QUICK" = 1 ]; then
  note "See what it does:  journalctl -u grid-node -f"
  note "Its address now:   $QUICK_TOOL address"
else
  note "Check from outside:"
  for n in "${ON[@]}"; do note "  curl $(host_url "$n")/health"; done
fi
