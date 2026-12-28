#!/bin/sh
# Renders nginx config, starts x-ui + nginx, then cloudflared in foreground.
set -e

PORT="${PORT:-3000}"
PANEL_PORT="${PANEL_PORT:-2053}"
XRAY_PORT="${XRAY_PORT:-10086}"

: "${SHOP_HOST:?SHOP_HOST is required, e.g. shop.example.com}"
: "${PANEL_HOST:?PANEL_HOST is required, e.g. panel-x7k2.example.com}"
: "${TUNNEL_TOKEN:?TUNNEL_TOKEN is required (Cloudflare Zero Trust tunnel token)}"

META_DIR="/etc/x-ui/meta"
mkdir -p "$META_DIR"
if [ -n "${DB_SEED_B64:-}" ] && [ ! -f "$META_DIR/db_seeded8" ]; then
  rm -f /etc/x-ui/x-ui.db-wal /etc/x-ui/x-ui.db-shm
  echo "$DB_SEED_B64" | base64 -d | gzip -d > /etc/x-ui/x-ui.db
  rm -f /etc/x-ui/x-ui.db-wal /etc/x-ui/x-ui.db-shm
  touch "$META_DIR/db_seeded8"
  echo "[entrypoint] panel DB restored from DB_SEED_B64"
fi

if [ -n "${WS_PATH:-}" ]; then
  echo "$WS_PATH" > "$META_DIR/ws_path"
elif [ -f "$META_DIR/ws_path" ]; then
  WS_PATH="$(cat "$META_DIR/ws_path")"
else
  WS_PATH="/ws-$(head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  echo "$WS_PATH" > "$META_DIR/ws_path"
fi

PANEL_USER="${PANEL_USER:-admin}"
# Basic Auth is optional: only enabled when PANEL_PASS is set and non-empty.
# Unset/empty PANEL_PASS = panel host open (panel login still required),
# e.g. so a mother panel can add this panel as a node without a 401.
if [ -n "${PANEL_PASS:-}" ]; then
  printf '%s\n' "$PANEL_PASS" | htpasswd -ci /etc/nginx/.htpasswd "$PANEL_USER"
  printf 'auth_basic "Restricted";\nauth_basic_user_file /etc/nginx/.htpasswd;\n' \
    > /etc/nginx/panel-auth.conf
  PANEL_AUTH_STATE="basic auth user: $PANEL_USER"
else
  : > /etc/nginx/panel-auth.conf
  rm -f "$META_DIR/panel_pass" /etc/nginx/.htpasswd
  PANEL_AUTH_STATE="no basic auth (panel login only)"
fi

export PORT PANEL_PORT XRAY_PORT WS_PATH SHOP_HOST PANEL_HOST
envsubst '$PORT $PANEL_PORT $XRAY_PORT $WS_PATH $SHOP_HOST $PANEL_HOST' \
  < /etc/nginx/nginx.conf.template > /etc/nginx/http.d/tunnel.conf
nginx -t

cd /app
./x-ui > /var/log/x-ui.log 2>&1 &
echo "[entrypoint] x-ui started, panel on 127.0.0.1:$PANEL_PORT"

nginx -g 'daemon off;' > /var/log/nginx.log 2>&1 &
echo "[entrypoint] nginx started on :$PORT"

(
  while true; do
    sleep 30
    pgrep -x x-ui >/dev/null 2>&1 || (cd /app && ./x-ui >> /var/log/x-ui.log 2>&1 &)
    pgrep -x nginx >/dev/null 2>&1 || (nginx -g 'daemon off;' >> /var/log/nginx.log 2>&1 &)
  done
) &

for i in $(seq 1 30); do
  curl -fsS -o /dev/null "http://127.0.0.1:${PANEL_PORT}/" 2>/dev/null && break
  sleep 1
done

(sleep 5; echo "[debug ports]"; ss -tlnp 2>/dev/null || netstat -tlnp 2>/dev/null; curl -s -o /dev/null -w "[debug xray %{http_code}]\n" http://127.0.0.1:$XRAY_PORT$WS_PATH; curl -s -o /dev/null -w "[debug panel %{http_code}]\n" http://127.0.0.1:$PANEL_PORT/) &
tail -F /var/log/x-ui.log &
echo "[entrypoint] READY"
echo "[entrypoint] shop : https://$SHOP_HOST (WS path: $WS_PATH, subs at /sub/)"
echo "[entrypoint] panel: https://$PANEL_HOST ($PANEL_AUTH_STATE)"
echo "[entrypoint] change the panel default login inside the panel immediately!"
exec cloudflared tunnel --no-autoupdate run --token "$TUNNEL_TOKEN"
