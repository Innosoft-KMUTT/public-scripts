#!/usr/bin/env bash
#
# restart-zero-services.sh
# หา docker service ที่ running = 0 แล้วสั่ง update --force
# - ข้าม service ที่ชื่อมีคำว่า "init"
# - default = dry-run, ต้องใส่ --confirm ถึงจะสั่งจริง
#
set -uo pipefail

CONFIRM=0
SKIP_PATTERN="init"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  -y, --confirm         สั่ง update --force จริง (default: dry-run)
  -s, --skip PATTERN    regex ชื่อ service ที่จะข้าม (default: "init")
  -h, --help            แสดง help
EOF
  exit 0
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -y|--confirm) CONFIRM=1; shift ;;
    -s|--skip)    SKIP_PATTERN="$2"; shift 2 ;;
    -h|--help)    usage ;;
    *) echo "Unknown option: $1" >&2; usage ;;
  esac
done

command -v docker >/dev/null 2>&1 || { echo "docker not found" >&2; exit 1; }
docker node ls >/dev/null 2>&1 || { echo "ต้องรันบน swarm manager node" >&2; exit 1; }

TARGETS=()
SKIPPED=()

while IFS=$'\t' read -r name replicas mode; do
  [[ -z "$name" ]] && continue

  # global mode: "2/2" ; replicated: "0/1"
  running="${replicas%%/*}"
  desired="${replicas##*/}"
  desired="${desired%% *}"   # ตัด suffix แบบ "(max 1 per node)"

  [[ "$running" =~ ^[0-9]+$ ]] || continue
  [[ "$running" -ne 0 ]] && continue
  [[ "$desired" == "0" ]] && continue   # ตั้งใจ scale 0 ไว้ ไม่ต้องยุ่ง

  if [[ "$name" =~ $SKIP_PATTERN ]]; then
    SKIPPED+=("$name ($replicas)")
    continue
  fi
  TARGETS+=("$name|$replicas|$mode")
done < <(docker service ls --format '{{.Name}}\t{{.Replicas}}\t{{.Mode}}')

echo "=== Services ที่ running = 0 ==="
if [[ ${#TARGETS[@]} -eq 0 ]]; then
  echo "(ไม่มี)"
else
  for t in "${TARGETS[@]}"; do
    IFS='|' read -r n r m <<< "$t"
    printf '  %-28s %-10s %s\n' "$n" "$r" "$m"
  done
fi

if [[ ${#SKIPPED[@]} -gt 0 ]]; then
  echo
  echo "=== ข้าม (ตรง pattern: $SKIP_PATTERN) ==="
  printf '  %s\n' "${SKIPPED[@]}"
fi

[[ ${#TARGETS[@]} -eq 0 ]] && exit 0

echo
if [[ $CONFIRM -eq 0 ]]; then
  echo "--- DRY RUN (ยังไม่สั่งอะไร) --- ใส่ --confirm เพื่อรันจริง"
  for t in "${TARGETS[@]}"; do
    IFS='|' read -r n _ _ <<< "$t"
    echo "  docker service update --force $n"
  done
  exit 0
fi

FAILED=()
for t in "${TARGETS[@]}"; do
  IFS='|' read -r n _ _ <<< "$t"
  echo ">>> docker service update --force $n"
  if docker service update --force --detach=false "$n"; then
    echo "    OK: $n"
  else
    echo "    FAILED: $n" >&2
    FAILED+=("$n")
  fi
  echo
done

echo "=== สรุป ==="
echo "ทั้งหมด: ${#TARGETS[@]}  |  ล้มเหลว: ${#FAILED[@]}"
[[ ${#FAILED[@]} -gt 0 ]] && { printf '  - %s\n' "${FAILED[@]}"; exit 1; }
exit 0