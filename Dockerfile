# Sanaei (3x-ui) panel on Railway behind a Cloudflare Tunnel.
#
# Panel installation follows the official method from the project's own
# GitHub (MHSanaei/3x-ui): the official Docker image published by the
# project, ghcr.io/mhsanaei/3x-ui. No third-party panel build is used.
# Quick Setup reference: https://github.com/MHSanaei/3x-ui
#
# Architecture:
#   cloudflared dials OUT to Cloudflare (token mode), so Railway only
#   sees an outbound connection. nginx on $PORT routes by Host:
#     SHOP_HOST  -> decoy shop site + Xray WebSocket + subscriptions
#     PANEL_HOST -> 3x-ui panel behind HTTP Basic Auth
#     other hosts (incl. *.up.railway.app) -> decoy shop only
#
# Required Railway variables: TUNNEL_TOKEN, SHOP_HOST, PANEL_HOST
# Optional: PANEL_USER, PANEL_PASS, WS_PATH, XRAY_PORT, PANEL_PORT
# Attach a Railway Volume at /etc/x-ui so data survives redeploys.
FROM ghcr.io/mhsanaei/3x-ui:v3.13.0

RUN apk add --no-cache nginx apache2-utils gettext curl \
    && curl -fsSL -o /usr/local/bin/cloudflared \
         https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64 \
    && chmod +x /usr/local/bin/cloudflared \
    && mkdir -p /var/www/shop /etc/nginx/http.d /var/log/nginx /var/lib/nginx /run/nginx

COPY entrypoint.sh /entrypoint.sh
COPY nginx/nginx.conf.template /etc/nginx/nginx.conf.template
COPY site/ /var/www/shop/

RUN chmod +x /entrypoint.sh && rm -f /etc/nginx/http.d/default.conf

ENV XUI_IN_DOCKER="true" \
    XUI_MAIN_FOLDER="/app" \
    PANEL_PORT="2053" \
    XRAY_PORT="10086" \
    WS_PATH=""

EXPOSE 3000
ENTRYPOINT ["/entrypoint.sh"]
