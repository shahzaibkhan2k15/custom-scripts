#!/usr/bin/env bash
#
# Updates nginx log_format in /etc/nginx/nginx.conf and /etc/nginx/additional_nginx_conf.
# Comments out the existing main/status_code_log format blocks and adds new formats
# with request/upstream timing variables.
#
# Run as normal user; sudo is used only where needed (backup, edit, nginx -t).

set -e

NGINX_CONF="/etc/nginx/nginx.conf"
ADDITIONAL_CONF="/etc/nginx/additional_nginx_conf"
BACKUP_SUFFIX=".bak.$(date +%Y%m%d_%H%M%S)"

die() { echo "Error: $*" >&2; exit 1; }

# --- 1. Backup (requires sudo to read/write under /etc/nginx) ---
sudo test -f "$NGINX_CONF"      || die "Not found: $NGINX_CONF"
sudo test -f "$ADDITIONAL_CONF" || die "Not found: $ADDITIONAL_CONF"
sudo cp -a "$NGINX_CONF"       "${NGINX_CONF}${BACKUP_SUFFIX}"
sudo cp -a "$ADDITIONAL_CONF"  "${ADDITIONAL_CONF}${BACKUP_SUFFIX}"
echo "Backed up: ${NGINX_CONF}${BACKUP_SUFFIX}"
echo "Backed up: ${ADDITIONAL_CONF}${BACKUP_SUFFIX}"

# --- 2. New log_format blocks (written to temp files to avoid quoting issues) ---
TMP_TIMED=$(mktemp)
TMP_STATUS=$(mktemp)
trap 'rm -f "$TMP_TIMED" "$TMP_STATUS"' EXIT

cat > "$TMP_TIMED" << 'TIMED_EOF'
	log_format timed '$remote_addr - $remote_user [$time_local] '
                 '"$request" $status $body_bytes_sent '
                 '"$http_referer" "$http_user_agent" '
                 'rt=$request_time uct=$upstream_connect_time '
                 'uht=$upstream_header_time urt=$upstream_response_time '
                 'xff="$http_x_forwarded_for"';
TIMED_EOF

cat > "$TMP_STATUS" << 'STATUS_EOF'
log_format status_code_log '$remote_addr - $remote_user [$time_local] '
                 '"$request" $status $body_bytes_sent '
                 '"$http_referer" "$http_user_agent" '
                 'rt=$request_time uct=$upstream_connect_time '
                 'uht=$upstream_header_time urt=$upstream_response_time '
                 'xff="$http_x_forwarded_for"';
STATUS_EOF

# --- 3. Update nginx.conf: comment out log_format main (3 lines), then insert timed (requires sudo) ---
# Range: from "log_format main" to the line containing http_x_forwarded_for and ending with '";
sudo sed -i.tmp -e '/^[[:space:]]*\(#\)*[[:space:]]*log_format main /,/.*\$http_x_forwarded_for.*'"'"'[[:space:]]*;[[:space:]]*$/s/^[[:space:]]*#*/#/' "$NGINX_CONF"
sudo rm -f "${NGINX_CONF}.tmp"

# Insert new log_format timed after the commented block (after line ending with '";)
sudo sed -i.tmp -e '/^#.*\$http_x_forwarded_for.*'"'"'[[:space:]]*;[[:space:]]*$/r '"$TMP_TIMED" "$NGINX_CONF"
sudo rm -f "${NGINX_CONF}.tmp"

echo "Updated: $NGINX_CONF (commented log_format main, added log_format timed)"

# --- 4. Update additional_nginx_conf: comment out status_code_log line, then insert new one (requires sudo) ---
sudo sed -i.tmp -e '/^[[:space:]]*\(#\)*[[:space:]]*log_format status_code_log /s/^[[:space:]]*#*/#/' "$ADDITIONAL_CONF"
sudo rm -f "${ADDITIONAL_CONF}.tmp"

sudo sed -i.tmp -e '/^#.*log_format status_code_log /r '"$TMP_STATUS" "$ADDITIONAL_CONF"
sudo rm -f "${ADDITIONAL_CONF}.tmp"

echo "Updated: $ADDITIONAL_CONF (commented old status_code_log, added new status_code_log)"

# --- 5. Test nginx config (sudo so it can read all included paths) ---
if command -v nginx &>/dev/null; then
  if sudo nginx -t 2>/dev/null; then
    echo "nginx -t passed. Reload with: sudo systemctl reload nginx (or: sudo nginx -s reload)"
  else
    echo "Warning: nginx -t failed. Restore backups if needed."
    exit 1
  fi
else
  echo "nginx not in PATH; skipping nginx -t. Review config and reload nginx manually."
fi
