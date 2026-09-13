#!/usr/bin/env bash
set -Eeuo pipefail
[[ ${EUID} -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
env_file=/etc/shopzy/shopzy.env
[[ -f "$env_file" && "$(stat -c %a "$env_file")" == 600 ]] || { echo "Missing protected ShopZy environment file." >&2; exit 1; }
set -a
# shellcheck disable=SC1090
source "$env_file"
set +a
read -r -s -p "ShopZy admin login password to verify (input hidden): " SHOPZY_ADMIN_PASSWORD < /dev/tty
echo
[[ -n "$SHOPZY_ADMIN_PASSWORD" ]] || { echo "Password is required." >&2; exit 1; }
export SHOPZY_ADMIN_PASSWORD SHOPZY_ADMIN_EMAIL=zohodesk@weltsphere.com
/opt/shopzy/venv/bin/python "$repo_dir/deploy/diagnose_auth.py"
unset SHOPZY_ADMIN_PASSWORD
