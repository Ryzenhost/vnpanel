#!/usr/bin/env bash
# =============================================================
#  AVM Panel - Menu cài đặt & quản lý
#  Đặt file này ngay trong thư mục gốc của AVM (cạnh avm.py)
#  Chạy:  sudo bash install.sh
# =============================================================

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="/opt/avm-panel"
VENV_DIR="$INSTALL_DIR/venv"
ENV_FILE="$INSTALL_DIR/.env"
DB_NAME="avm.db"
SERVICE_NAME="avm-panel"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;36m'; NC='\033[0m'
info() { echo -e "${BLUE}[*]${NC} $*"; }
ok()   { echo -e "${GREEN}[+]${NC} $*"; }
warn() { echo -e "${YELLOW}[!]${NC} $*"; }
err()  { echo -e "${RED}[-]${NC} $*"; }
pause() { echo; read -r -p "Nhấn Enter để quay lại menu..." _; }

# ---------- Tiện ích ----------
require_root() {
    if [[ $EUID -ne 0 ]]; then
        err "Cần quyền root. Chạy: sudo bash install.sh"
        exit 1
    fi
}

is_installed() {
    [[ -f "$ENV_FILE" && -x "$VENV_DIR/bin/python" ]]
}

get_env() {
    grep -E "^$1=" "$ENV_FILE" 2>/dev/null | head -n1 | cut -d= -f2-
}

set_env() {
    local k="$1" v="$2" tmp
    tmp="$(mktemp)"
    grep -v "^${k}=" "$ENV_FILE" 2>/dev/null > "$tmp"
    printf '%s=%s\n' "$k" "$v" >> "$tmp"
    mv "$tmp" "$ENV_FILE"
    chmod 600 "$ENV_FILE"
}

ensure_pkg() {
    command -v "$1" >/dev/null 2>&1 || {
        apt-get update -y >/dev/null 2>&1
        DEBIAN_FRONTEND=noninteractive apt-get install -y "$2" >/dev/null 2>&1
    }
}

port_in_use() {
    command -v ss >/dev/null 2>&1 || return 1
    ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1$"
}

# Nhập port (kết quả lưu vào PORT_IN)
ask_port() {
    local p
    while true; do
        read -r -p "Nhập port cho panel [8080]: " p
        p="${p:-8080}"
        if [[ ! "$p" =~ ^[0-9]+$ ]] || (( p < 1 || p > 65535 )); then
            warn "Port không hợp lệ."
            continue
        fi
        # Cho phép nếu chính panel đang dùng port này
        if port_in_use "$p" && ! { [[ "$p" == "$(get_env PORT)" ]] && systemctl is-active --quiet "$SERVICE_NAME"; }; then
            warn "Port $p đang được dùng, chọn port khác."
            continue
        fi
        PORT_IN="$p"
        return
    done
}

# Nhập tài khoản admin (kết quả: ADMIN_USER, ADMIN_PASS)
ask_admin() {
    while true; do
        read -r -p "Tên tài khoản admin [admin]: " ADMIN_USER
        ADMIN_USER="${ADMIN_USER:-admin}"
        [[ "$ADMIN_USER" =~ ^[A-Za-z0-9_.-]{3,32}$ ]] && break
        warn "Tên 3-32 ký tự, chỉ gồm chữ, số, _ . -"
    done
    while true; do
        read -r -s -p "Mật khẩu admin (tối thiểu 6 ký tự): " ADMIN_PASS; echo
        read -r -s -p "Nhập lại mật khẩu: " ADMIN_PASS2; echo
        if [[ ${#ADMIN_PASS} -lt 6 ]]; then
            warn "Mật khẩu quá ngắn."
            continue
        fi
        [[ "$ADMIN_PASS" == "$ADMIN_PASS2" ]] && break
        warn "Mật khẩu không khớp, nhập lại."
    done
}

# ---------- 1. Cài đặt ----------
install_panel() {
    echo; info "=== CÀI ĐẶT AVM PANEL ==="

    if [[ ! -f "$SRC_DIR/avm.py" || ! -f "$SRC_DIR/requirements.txt" ]]; then
        err "Không thấy avm.py / requirements.txt cạnh install.sh"
        pause; return
    fi

    if is_installed; then
        warn "Đã cài tại $INSTALL_DIR. Cài lại sẽ giữ database hiện có."
        read -r -p "Tiếp tục? [y/N]: " c
        [[ "$c" =~ ^[yY]$ ]] || { pause; return; }
    fi

    read -r -p "Tên panel [AVM PANEL]: " PANEL_NAME_IN
    PANEL_NAME_IN="${PANEL_NAME_IN:-AVM PANEL}"
    ask_port
    read -r -p "Chỉ cho truy cập qua localhost (khuyên dùng khi dùng Cloudflare Tunnel)? [Y/n]: " lh
    if [[ "$lh" =~ ^[nN]$ ]]; then HOST_IN="0.0.0.0"; else HOST_IN="127.0.0.1"; fi
    ask_admin

    info "Cài gói hệ thống..."
    apt-get update -y >/dev/null 2>&1 || warn "apt update lỗi, vẫn tiếp tục"
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        python3 python3-venv python3-pip rsync curl ca-certificates sqlite3 iproute2 \
        >/dev/null 2>&1 || warn "Một số gói hệ thống lỗi, kiểm tra lại nếu panel không chạy"
    DEBIAN_FRONTEND=noninteractive apt-get install -y lxc >/dev/null 2>&1 \
        || warn "Không cài được LXC tự động (cần để tạo VPS, cài thủ công bằng: apt install lxc)"

    info "Sao chép file vào $INSTALL_DIR ..."
    mkdir -p "$INSTALL_DIR"
    if [[ "$SRC_DIR" != "$INSTALL_DIR" ]]; then
        # Không ghi đè database đang có
        rsync -a --exclude '__pycache__' --exclude '.vscode' --exclude 'avm.log' \
              --exclude "$DB_NAME" --exclude '.env' "$SRC_DIR/" "$INSTALL_DIR/" || {
            err "Sao chép thất bại"; pause; return; }
    fi
    mkdir -p "$INSTALL_DIR/backups" "$INSTALL_DIR/static/uploads/profiles" \
             "$INSTALL_DIR/static/uploads/settings" "$INSTALL_DIR/static/uploads/os_icons"

    info "Cài môi trường Python (có thể mất vài phút)..."
    if [[ ! -x "$VENV_DIR/bin/python" ]]; then
        python3 -m venv "$VENV_DIR" || { err "Không tạo được venv"; pause; return; }
    fi
    "$VENV_DIR/bin/pip" install -q --upgrade pip >/dev/null 2>&1
    "$VENV_DIR/bin/pip" install -q -r "$INSTALL_DIR/requirements.txt" || {
        err "pip install lỗi, xem thông báo ở trên"; pause; return; }

    info "Ghi cấu hình..."
    touch "$ENV_FILE"; chmod 600 "$ENV_FILE"
    set_env PANEL_NAME "$PANEL_NAME_IN"
    set_env PORT "$PORT_IN"
    set_env HOST "$HOST_IN"
    set_env DATABASE_PATH "$INSTALL_DIR/$DB_NAME"
    set_env DEBUG_MODE "False"
    if [[ -z "$(get_env SECRET_KEY)" ]]; then
        set_env SECRET_KEY "$("$VENV_DIR/bin/python" -c 'import secrets; print(secrets.token_urlsafe(48))')"
    fi

    info "Khởi tạo database và tài khoản admin..."
    (
        cd "$INSTALL_DIR" || exit 1
        AVM_ADMIN_USER="$ADMIN_USER" AVM_ADMIN_PASS="$ADMIN_PASS" \
        MAIN_ADMIN_USERNAME="$ADMIN_USER" MAIN_ADMIN_PASSWORD="$ADMIN_PASS" \
        DATABASE_PATH="$INSTALL_DIR/$DB_NAME" \
        "$VENV_DIR/bin/python" - <<'PY'
import os, sqlite3, sys
sys.path.insert(0, os.getcwd())
import avm  # tạo bảng + admin chính nếu chưa có
from werkzeug.security import generate_password_hash

user = os.environ["AVM_ADMIN_USER"]
pw = os.environ["AVM_ADMIN_PASS"]
conn = sqlite3.connect(os.environ["DATABASE_PATH"])
cur = conn.cursor()
cur.execute("SELECT id FROM users WHERE is_main_admin = 1 ORDER BY id LIMIT 1")
row = cur.fetchone()
if not row:
    print("Không tạo được tài khoản admin chính")
    sys.exit(1)
cur.execute("UPDATE users SET username = ?, password_hash = ? WHERE id = ?",
            (user, generate_password_hash(pw), row[0]))
conn.commit()
print("admin OK")
PY
    ) || { err "Khởi tạo database thất bại"; pause; return; }

    chmod -R u+rwX "$INSTALL_DIR"

    info "Tạo service systemd..."
    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=AVM Panel
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
WorkingDirectory=$INSTALL_DIR
EnvironmentFile=$ENV_FILE
ExecStart=$VENV_DIR/bin/python $INSTALL_DIR/avm.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable "$SERVICE_NAME" >/dev/null 2>&1
    systemctl restart "$SERVICE_NAME"

    sleep 4
    local code
    code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT_IN/" || true)"
    echo
    if [[ "$code" =~ ^[23] ]]; then
        ok "AVM Panel đã chạy!"
    else
        warn "Panel chưa phản hồi (HTTP $code). Xem log: journalctl -u $SERVICE_NAME -n 50"
    fi
    echo "  Địa chỉ local : http://127.0.0.1:$PORT_IN"
    echo "  Tài khoản admin: $ADMIN_USER"
    echo "  Tiếp theo     : chọn mục 2 để tạo Cloudflare Tunnel"
    unset ADMIN_PASS ADMIN_PASS2
    pause
}

# ---------- 2. Cloudflare Tunnel ----------
install_cloudflared() {
    if command -v cloudflared >/dev/null 2>&1; then
        ok "cloudflared đã có sẵn"
        return 0
    fi
    local arch
    case "$(dpkg --print-architecture)" in
        amd64) arch="amd64" ;;
        arm64) arch="arm64" ;;
        armhf) arch="arm" ;;
        *) err "Kiến trúc không hỗ trợ"; return 1 ;;
    esac
    info "Tải cloudflared..."
    curl -fsSL -o /tmp/cloudflared.deb \
        "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${arch}.deb" \
        || { err "Tải cloudflared thất bại, kiểm tra kết nối mạng"; return 1; }
    if ! dpkg -i /tmp/cloudflared.deb >/dev/null 2>&1; then
        apt-get install -f -y >/dev/null 2>&1
    fi
    command -v cloudflared >/dev/null 2>&1 || { err "Cài cloudflared thất bại"; return 1; }
    ok "Đã cài cloudflared"
}

cloudflare_setup() {
    echo; info "=== CLOUDFLARE TUNNEL ==="
    if ! is_installed; then
        err "Hãy cài panel trước (mục 1)."
        pause; return
    fi
    local port raw token
    port="$(get_env PORT)"

    echo "Trên Cloudflare Zero Trust:"
    echo "  Networks > Tunnels > Create a tunnel > Cloudflared"
    echo "  Chọn môi trường: Debian  ->  copy token (đoạn sau 'service install')"
    echo "  Sau khi tạo, ở Public Hostname đặt Service là:  HTTP://localhost:$port"
    echo

    install_cloudflared || { pause; return; }

    while true; do
        read -r -p "Dán token Cloudflare (Enter trống để hỏi lại, Ctrl+C để thoát): " raw
        if [[ -z "$raw" ]]; then
            warn "Chưa dán token, hãy dán token rồi nhấn Enter."
            continue
        fi
        token="$(printf '%s' "$raw" | grep -oE 'eyJ[A-Za-z0-9+/=_-]+' | tail -n1)"
        if [[ -z "$token" || ${#token} -lt 60 ]]; then
            warn "Không nhận ra token hợp lệ, thử dán lại."
            continue
        fi
        break
    done

    cloudflared service uninstall >/dev/null 2>&1 || true
    if cloudflared service install "$token" >/dev/null 2>&1; then
        sleep 3
        if systemctl is-active --quiet cloudflared; then
            ok "Tunnel đã chạy. Đảm bảo Public Hostname trỏ tới http://localhost:$port"
        else
            warn "Tunnel đã cài nhưng chưa chạy. Xem log: journalctl -u cloudflared -n 50"
        fi
    else
        err "Cài tunnel thất bại. Kiểm tra lại token."
    fi
    unset token raw
    pause
}

# ---------- 3. Gỡ cài đặt ----------
uninstall_panel() {
    echo; info "=== GỠ CÀI ĐẶT ==="
    read -r -p "Gõ 'yes' để xác nhận gỡ AVM Panel: " c
    if [[ "$c" != "yes" ]]; then warn "Đã hủy."; pause; return; fi

    systemctl stop "$SERVICE_NAME" 2>/dev/null
    systemctl disable "$SERVICE_NAME" 2>/dev/null
    rm -f "$SERVICE_FILE"
    systemctl daemon-reload
    ok "Đã gỡ service panel"

    if systemctl list-unit-files 2>/dev/null | grep -q '^cloudflared'; then
        read -r -p "Gỡ luôn Cloudflare Tunnel service? [y/N]: " c
        if [[ "$c" =~ ^[yY]$ ]]; then
            cloudflared service uninstall >/dev/null 2>&1 && ok "Đã gỡ tunnel service"
        fi
    fi

    read -r -p "Xóa toàn bộ dữ liệu tại $INSTALL_DIR (gồm database)? [y/N]: " c
    if [[ "$c" =~ ^[yY]$ ]]; then
        if [[ -f "$INSTALL_DIR/$DB_NAME" ]]; then
            local bk="/root/avm-backup-$(date +%Y%m%d-%H%M%S).db"
            cp -a "$INSTALL_DIR/$DB_NAME" "$bk" && ok "Đã sao lưu database vào $bk"
        fi
        rm -rf "$INSTALL_DIR"
        ok "Đã xóa $INSTALL_DIR"
    else
        ok "Giữ lại dữ liệu tại $INSTALL_DIR"
    fi
    pause
}

# ---------- 4. Cập nhật ----------
update_panel() {
    echo; info "=== CẬP NHẬT ==="
    if ! is_installed; then
        err "Chưa cài đặt panel (mục 1)."
        pause; return
    fi
    if [[ "$SRC_DIR" == "$INSTALL_DIR" ]]; then
        err "Hãy đặt bản code mới vào thư mục khác rồi chạy install.sh từ đó."
        pause; return
    fi
    if [[ ! -f "$SRC_DIR/avm.py" ]]; then
        err "Không thấy avm.py cạnh install.sh"
        pause; return
    fi
    read -r -p "Cập nhật từ $SRC_DIR ? [y/N]: " c
    [[ "$c" =~ ^[yY]$ ]] || { pause; return; }

    info "Dừng panel và sao lưu database..."
    systemctl stop "$SERVICE_NAME" 2>/dev/null
    mkdir -p "$INSTALL_DIR/backups"
    if [[ -f "$INSTALL_DIR/$DB_NAME" ]]; then
        cp -a "$INSTALL_DIR/$DB_NAME" "$INSTALL_DIR/backups/avm-$(date +%Y%m%d-%H%M%S).db"
        ok "Đã sao lưu database"
    fi

    info "Cập nhật code (giữ nguyên .env, database, uploads)..."
    rsync -a --exclude '__pycache__' --exclude '.vscode' --exclude 'avm.log' \
          --exclude "$DB_NAME" --exclude '.env' --exclude 'backups' \
          --exclude 'static/uploads' "$SRC_DIR/" "$INSTALL_DIR/" || {
        err "Cập nhật code thất bại"; systemctl start "$SERVICE_NAME"; pause; return; }

    "$VENV_DIR/bin/pip" install -q -r "$INSTALL_DIR/requirements.txt" || warn "pip install có lỗi"
    chmod -R u+rwX "$INSTALL_DIR"

    systemctl start "$SERVICE_NAME"
    ok "Đã cập nhật xong"
    pause
}

# ---------- Menu chính ----------
main_menu() {
    while true; do
        clear 2>/dev/null || true
        echo "======================================"
        echo "           AVM PANEL - SETUP"
        echo "======================================"
        if is_installed; then
            echo " Trạng thái: đã cài (port $(get_env PORT))"
        else
            echo " Trạng thái: chưa cài"
        fi
        echo
        echo " 1) Cài đặt panel"
        echo " 2) Cloudflare Tunnel"
        echo " 3) Gỡ cài đặt"
        echo " 4) Cập nhật"
        echo " 0) Thoát"
        echo
        read -r -p "Chọn: " choice || { echo; exit 0; }
        case "$choice" in
            1) install_panel ;;
            2) cloudflare_setup ;;
            3) uninstall_panel ;;
            4) update_panel ;;
            0) echo "Tạm biệt!"; exit 0 ;;
            *) warn "Lựa chọn không hợp lệ"; sleep 1 ;;
        esac
    done
}

require_root
main_menu
