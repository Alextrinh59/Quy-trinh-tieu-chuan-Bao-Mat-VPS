#!/usr/bin/env bash
# =============================================================================
#  vps-harden.sh — Quy trình tiêu chuẩn bảo mật máy chủ VPS (phiên bản 2.0)
# -----------------------------------------------------------------------------
#  Mô tả:   Tự động hóa 10 giai đoạn bảo mật theo bộ quy chuẩn nội bộ.
#           Mỗi giai đoạn chạy độc lập, in thông báo rõ ràng trước và sau.
#           Kết thúc sẽ xuất: báo cáo Markdown, báo cáo HTML và thư mục
#           chứa các tệp bí mật (secret) cần bảo quản riêng.
#
#  Cách chạy:
#     sudo bash vps-harden.sh --all --level L1
#     sudo bash vps-harden.sh --ssh --firewall
#     sudo bash vps-harden.sh --help
#
#  Mã hoá ký tự: UTF-8 (tiếng Việt có dấu). Mở bằng trình soạn thảo hỗ trợ
#  UTF-8. Trên terminal Linux/macOS hiển thị bình thường.
# =============================================================================

set -euo pipefail

# ------------------------------ Biến cấu hình -------------------------------
# Có thể ghi đè bằng biến môi trường trước khi chạy, hoặc sửa trực tiếp ở đây.
HOSTNAME="${HOSTNAME:-vps-prod-01}"
TZ="${TZ:-Asia/Ho_Chi_Minh}"
TMP_SIZE="${TMP_SIZE:-1G}"
ADMIN_USER="${ADMIN_USER:-admin_ops}"
PUB_KEY="${PUB_KEY:-}"                      # Nội dung khóa công khai (ssh-ed25519 ...)
LAN_SUBNET="${LAN_SUBNET:-192.168.1.0/24}"  # Dải mạng nội bộ công ty
DEV_PORTS="${DEV_PORTS:-}"                  # Ví dụ: "22,3000,8080"; bỏ trống = cho phép cả dải
WITH_TAILSCALE="${WITH_TAILSCALE:-no}"      # yes / no
F2B_MAXRETRY="${F2B_MAXRETRY:-5}"
TS_AUTHKEY="${TS_AUTHKEY:-}"                # Khóa Tailscale (tùy chọn)
CF_TUNNEL_TOKEN="${CF_TUNNEL_TOKEN:-}"      # Token Cloudflare (tùy chọn)
CF_TUNNEL_NAME="${CF_TUNNEL_NAME:-vps-tunnel}"
CF_HOSTNAME="${CF_HOSTNAME:-}"              # Tên miền, ví dụ: vault.congty.vn
ORIGIN_PORT="${ORIGIN_PORT:-4000}"
BACKUP_REPO="${BACKUP_REPO:-}"              # Ví dụ: s3:https://... hoặc đường dẫn
RESTIC_PASSWORD="${RESTIC_PASSWORD:-}"
BACKUP_PATHS="${BACKUP_PATHS:-/var/www /etc}"
DISK_ALERT_THRESHOLD="${DISK_ALERT_THRESHOLD:-80}"
OUT_DIR="${OUT_DIR:-/root/vps-hardening-ket-qua}"   # Nơi xuất báo cáo + secret

# ------------------------------ Màu in màn hình -----------------------------
C_RESET=$'\033[0m'
C_BOLD=$'\033[1m'
C_GREEN=$'\033[32m'
C_YELLOW=$'\033[33m'
C_RED=$'\033[31m'
C_CYAN=$'\033[36m'

# ------------------------------ Bộ đệm báo cáo ------------------------------
REPORT_LINES=()          # Dòng của báo cáo Markdown
SECRET_FILES=()          # Danh sách tệp bí mật đã thu thập

# ------------------------------ Hàm tiện ích --------------------------------
info()  { printf '%s[INFO ]%s %s\n' "$C_CYAN" "$C_RESET" "$*"; }
ok()    { printf '%s[ OK  ]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn()  { printf '%s[CANH ]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
err()   { printf '%s[ LOI ]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()   { err "$*"; exit 1; }

rpt() { REPORT_LINES+=("$1"); }

banner() {
    # In một dải phân cách lớn trên màn hình để tách các giai đoạn.
    local title="$1"
    local width=78
    local line; printf -v line '%*s' "$width" ''; line=${line// /=}
    printf '\n%s\n' "$C_BOLD$line$C_RESET"
    printf '%s\n' "$C_BOLD# $title$C_RESET"
    printf '%s\n%s\n\n' "$C_BOLD$line$C_RESET" "$C_RESET"
    rpt ""
    rpt "## $title"
}

# Kiểm tra quyền root
require_root() {
    if [[ $EUID -ne 0 ]]; then
        die "Phải chạy bằng quyền root. Ví dụ: sudo bash vps-harden.sh --all"
    fi
}

# Lấy phiên bản hệ điều hành dạng chữ thường: ubuntu-22.04, debian-12 ...
detect_os() {
    . /etc/os-release 2>/dev/null || true
    printf '%s-%s' "${ID:-unknown}" "${VERSION_CODENAME:-unknown}"
}

# ------------------------------ Phần khai báo giai đoạn ----------------------
PHASES_RUN=()

run_phase() {
    local fn="$1" name="$2"
    banner "$name"
    "$fn"
    PHASES_RUN+=("$name")
    ok "Hoàn tất giai đoạn: $name"
    rpt ""
    rpt "_Trạng thái: hoàn tất._"
    rpt ""
}

# =============================================================================
#  GIAI ĐOẠN 0 — Chuẩn bị và kiểm tra an toàn
# =============================================================================
phase_precheck() {
    info "Kiểm tra môi trường hệ thống..."
    local OS; OS="$(detect_os)"
    rpt "### Giai đoạn 0 — Chuẩn bị và kiểm tra an toàn"
    rpt "- Hệ điều hành: \`$(cat /etc/os-release 2>/dev/null | grep PRETTY_NAME | cut -d= -f2 | tr -d '\"')\`"
    rpt "- Kiểu ảo hóa: \`$(systemd-detect-virt 2>/dev/null || echo 'không xác định')\`"
    rpt "- Hostname: \`$(hostname)\`"
    rpt "- CPU: \`$(nproc)\` nhân"
    rpt "- RAM: \`$(free -h | awk '/Mem:/{print $2}')\`"
    rpt "- Ổ đĩa /: \`$(df -h / | awk 'NR==2{print $2" (dùng "$5")"}')\`"

    echo "------------------------------------------------------------"
    echo "  LƯU Ý TRƯỚC KHI TIẾP TỤC (bắt buộc):"
    echo "  - Mở sẵn console dự phòng (noVNC/Serial) của nhà cung cấp."
    echo "  - Giữ ít nhất 2 phiên SSH đang mở để có đường lui."
    echo "  - Chuẩn bị khóa công khai qua biến PUB_KEY."
    echo "------------------------------------------------------------"
    if [[ "$(systemd-detect-virt 2>/dev/null || true)" == "lxc" ]]; then
        warn "Máy chủ là container LXC. Giai đoạn 1 (swap) và Giai đoạn 5 (Tailscale/TUN) sẽ có hành vi khác."
        rpt "- Lưu ý: phát hiện môi trường LXC — một số bước sẽ được điều chỉnh."
    fi
    ok "Giai đoạn 0 hoàn tất (chỉ kiểm tra, chưa thay đổi gì)."
}

# =============================================================================
#  GIAI ĐOẠN 1 — Thiết lập hệ thống nền tảng
# =============================================================================
phase_base() {
    info "Cập nhật danh sách gói và nâng cấp..."
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get full-upgrade -y

    info "Cài đặt bộ công cụ bảo mật và quản trị..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        ufw fail2ban unattended-upgrades curl ca-certificates vim sudo logrotate

    info "Đặt tên máy chủ: $HOSTNAME"
    hostnamectl set-hostname "$HOSTNAME"

    info "Đặt múi giờ: $TZ"
    timedatectl set-timezone "$TZ" || warn "Không đặt được múi giờ (container có thể không cho phép)."

    # Swap: trên LXC/ZFS không tạo được swap file, chỉ ghi nhận RAM.
    info "Kiểm tra RAM và trạng thái swap..."
    local swap_now; swap_now="$(swapon --show | tail -n +1 | wc -l)"
    if [[ "$swap_now" -eq 0 ]]; then
        warn "Không có swap (bình thường với LXC/ZFS). Ghi nhận RAM thực tế."
    fi

    # tmpfs cho /tmp
    info "Giới hạn /tmp bằng tmpfs ${TMP_SIZE}..."
    if ! grep -q '^tmpfs /tmp ' /etc/fstab 2>/dev/null; then
        printf 'tmpfs /tmp tmpfs defaults,nosuid,nodev,size=%s 0 0\n' "$TMP_SIZE" >> /etc/fstab
    fi
    mount /tmp 2>/dev/null || warn "Không mount /tmp được; kiểm tra sau khi khởi động lại."

    # Giới hạn nhật ký systemd
    info "Giới hạn nhật ký systemd ở mức 500 MB..."
    mkdir -p /etc/systemd/journald.conf.d
    cat > /etc/systemd/journald.conf.d/limit.conf <<'EOF'
[Journal]
SystemMaxUse=500M
SystemMaxFileSize=50M
EOF
    systemctl restart systemd-journald 2>/dev/null || warn "Không khởi động lại journald (có thể do container)."

    rpt "### Giai đoạn 1 — Thiết lập hệ thống nền tảng"
    rpt "- Đã cập nhật và nâng cấp toàn bộ gói."
    rpt "- Đã cài ufw, fail2ban, unattended-upgrades và các công cụ cơ bản."
    rpt "- Hostname: \`$HOSTNAME\` · Múi giờ: \`$TZ\`."
    rpt "- \`/tmp\` dùng tmpfs ${TMP_SIZE}; nhật ký giới hạn 500 MB."
}

# =============================================================================
#  GIAI ĐOẠN 2 — Quản lý tài khoản và siết chặt SSH
# =============================================================================
phase_ssh() {
    if [[ -z "$PUB_KEY" ]]; then
        die "Thiếu PUB_KEY. Hãy đặt biến PUB_KEY bằng nội dung khóa công khai trước khi chạy giai đoạn SSH."
    fi

    info "Tạo tài khoản quản trị: $ADMIN_USER"
    if ! id "$ADMIN_USER" &>/dev/null; then
        adduser --disabled-password --gecos "" "$ADMIN_USER"
    else
        warn "Tài khoản $ADMIN_USER đã tồn tại, bỏ qua bước tạo."
    fi
    usermod -aG sudo "$ADMIN_USER"

    info "Cài khóa công khai cho $ADMIN_USER..."
    install -d -m 700 -o "$ADMIN_USER" -g "$ADMIN_USER" "/home/$ADMIN_USER/.ssh"
    printf '%s\n' "$PUB_KEY" > "/home/$ADMIN_USER/.ssh/authorized_keys"
    chown "$ADMIN_USER:$ADMIN_USER" "/home/$ADMIN_USER/.ssh/authorized_keys"
    chmod 600 "/home/$ADMIN_USER/.ssh/authorized_keys"

    info "Ghi cấu hình siết chặt SSH..."
    cat > /etc/ssh/sshd_config.d/00-hardening.conf <<EOF
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
X11Forwarding no
AllowUsers $ADMIN_USER
EOF

    info "Kiểm tra cú pháp cấu hình SSH..."
    sshd -t

    info "Khởi động lại dịch vụ SSH..."
    if systemctl is-active ssh &>/dev/null; then
        systemctl restart ssh
    elif systemctl is-active sshd &>/dev/null; then
        systemctl restart sshd
    else
        warn "Không xác định được dịch vụ SSH (ssh/sshd); hãy khởi động lại thủ công."
    fi

    info "Khóa mật khẩu tài khoản root..."
    passwd -l root

    rpt "### Giai đoạn 2 — Quản lý tài khoản và siết chặt SSH"
    rpt "- Tài khoản quản trị: \`$ADMIN_USER\` (nhóm sudo)."
    rpt "- Đã cài khóa công khai vào \`authorized_keys\`."
    rpt "- Đã ghi \`00-hardening.conf\` và khóa mật khẩu \`root\`."
    warn "QUAN TRỌNG: trước khi đóng phiên hiện tại, hãy mở phiên mới và đăng nhập bằng khóa để xác nhận."
}

# =============================================================================
#  GIAI ĐOẠN 3 — Tường lửa cấp máy chủ
# =============================================================================
phase_firewall() {
    info "Thiết lập chính sách UFW..."
    ufw default deny incoming
    ufw default allow outgoing

    if [[ -n "$DEV_PORTS" ]]; then
        info "Cho phép dải $LAN_SUBNET truy cập các cổng: $DEV_PORTS"
        ufw allow from "$LAN_SUBNET" to any port "$DEV_PORTS" proto tcp
    else
        info "Cho phép toàn bộ dải mạng nội bộ: $LAN_SUBNET"
        ufw allow from "$LAN_SUBNET"
    fi

    if [[ "$WITH_TAILSCALE" == "yes" ]]; then
        info "Cho phép lưu lượng qua giao diện Tailscale..."
        ufw allow in on tailscale0 2>/dev/null || warn "Chưa có giao diện tailscale0 (sẽ cấu hình sau ở giai đoạn 5)."
    fi

    info "Kích hoạt tường lửa..."
    ufw --force enable

    rpt "### Giai đoạn 3 — Tường lửa cấp máy chủ"
    rpt "- Chính sách: từ chối chiều đến, cho phép chiều đi."
    rpt "- Cho phép dải mạng nội bộ: \`$LAN_SUBNET\`."
    rpt "- Trạng thái: \`$(ufw status | head -n1)\`"
}

# =============================================================================
#  GIAI ĐOẠN 4 — Cơ chế phòng vệ và cập nhật tự động
# =============================================================================
phase_protection() {
    info "Cấu hình Fail2ban..."
    cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
banaction = ufw

[sshd]
enabled = true
maxretry = $F2B_MAXRETRY
EOF
    systemctl enable --now fail2ban 2>/dev/null || warn "Không khởi động fail2ban."

    info "Bật tự động cập nhật bản vá bảo mật..."
    echo 'unattended-upgrades unattended-upgrades/enable_auto_updates boolean true' \
        | debconf-set-selections
    DEBIAN_FRONTEND=noninteractive dpkg-reconfigure -f noninteractive unattended-upgrades

    rpt "### Giai đoạn 4 — Cơ chế phòng vệ và cập nhật tự động"
    rpt "- Fail2ban: jail \`sshd\`, tối đa $F2B_MAXRETRY lần sai, đồng bộ vào UFW."
    rpt "- Unattended-Upgrades: chỉ tự cài bản vá bảo mật."
}

# =============================================================================
#  GIAI ĐOẠN 5 — Mạng riêng cho truy cập từ xa
# =============================================================================
phase_tailscale() {
    info "Cài đặt Tailscale..."
    curl -fsSL https://tailscale.com/install.sh | sh

    if [[ ! -e /dev/net/tun ]]; then
        warn "Không có thiết bị TUN (/dev/net/tun). Chuyển sang chế độ userspace networking."
        cat > /etc/default/tailscaled <<'EOF'
FLAGS="--tun=userspace-networking --socks5-server=localhost:1055 --outbound-http-proxy-listen=localhost:1055"
EOF
        systemctl reset-failed tailscaled 2>/dev/null || true
        systemctl restart tailscaled
    fi

    if [[ -n "$TS_AUTHKEY" ]]; then
        tailscale up --ssh --authkey="$TS_AUTHKEY"
    else
        tailscale up --ssh
        warn "Chưa có TS_AUTHKEY. Hãy mở đường dẫn xác thực ở trên trên trình duyệt để cho phép thiết bị."
    fi

    rpt "### Giai đoạn 5 — Mạng riêng cho truy cập từ xa"
    rpt "- Tailscale đã cài đặt và kết nối (dùng \`--ssh\`)."
    if [[ ! -e /dev/net/tun ]]; then
        rpt "- Chạy ở chế độ userspace networking (container không có thiết bị TUN)."
    fi
}

# =============================================================================
#  GIAI ĐOẠN 6 — Công cụ làm việc và phát triển
# =============================================================================
phase_devtools() {
    info "Cài đặt tmux và Git..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y tmux git

    # Cấu hình tmux cho người dùng quản trị (nếu đã có)
    if id "$ADMIN_USER" &>/dev/null; then
        local home_dir; home_dir="$(getent passwd "$ADMIN_USER" | cut -d: -f6)"
        printf 'set -g mouse on\nset -g history-limit 50000\n' > "$home_dir/.tmux.conf"
        chown "$ADMIN_USER:$ADMIN_USER" "$home_dir/.tmux.conf"
    fi

    rpt "### Giai đoạn 6 — Công cụ làm việc và phát triển"
    rpt "- Đã cài tmux và Git."
    rpt "- Cấu hình tmux: bật chuột, lịch sử 50.000 dòng."
}

# =============================================================================
#  GIAI ĐOẠN 7 — Công khai dịch vụ web
# =============================================================================
phase_tunnel() {
    info "Cài đặt cloudflared..."
    if ! command -v cloudflared &>/dev/null; then
        curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg \
            | gpg --dearmor -o /usr/share/keyrings/cloudflare-main.gpg
        echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" \
            > /etc/apt/sources.list.d/cloudflared.list
        apt-get update -y
        DEBIAN_FRONTEND=noninteractive apt-get install -y cloudflared
    fi

    if [[ -n "$CF_TUNNEL_TOKEN" ]]; then
        cloudflared service install "$CF_TUNNEL_TOKEN"
    elif [[ -n "$CF_HOSTNAME" ]]; then
        cloudflared tunnel create "$CF_TUNNEL_NAME"
        cloudflared tunnel route dns "$CF_TUNNEL_NAME" "$CF_HOSTNAME"
        cat > /etc/cloudflared/config.yml <<EOF
tunnel: $CF_TUNNEL_NAME
credentials-file: /root/.cloudflared/$CF_TUNNEL_NAME.json
ingress:
  - hostname: $CF_HOSTNAME
    service: http://127.0.0.1:$ORIGIN_PORT
  - service: http_status:404
EOF
        cloudflared service install
    else
        warn "Chưa có CF_TUNNEL_TOKEN hoặc CF_HOSTNAME. Chạy thủ công: cloudflared tunnel login rồi tạo tunnel."
    fi

    systemctl enable --now cloudflared 2>/dev/null || warn "Không khởi động dịch vụ cloudflared."

    rpt "### Giai đoạn 7 — Công khai dịch vụ web"
    rpt "- Đã cài cloudflared và cài làm dịch vụ hệ thống."
    [[ -n "$CF_HOSTNAME" ]] && rpt "- Tên miền: \`$CF_HOSTNAME\` → \`http://127.0.0.1:$ORIGIN_PORT\`."
}

# =============================================================================
#  GIAI ĐOẠN 8 — Sao lưu và phục hồi dữ liệu
# =============================================================================
phase_backup() {
    info "Cài đặt restic..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y restic

    if [[ -z "$BACKUP_REPO" || -z "$RESTIC_PASSWORD" ]]; then
        warn "Chưa đủ BACKUP_REPO và RESTIC_PASSWORD. Ghi đè biến để cấu hình; phần này bỏ qua."
        rpt "### Giai đoạn 8 — Sao lưu và phục hồi dữ liệu"
        rpt "- Chưa triển khai: thiếu BACKUP_REPO hoặc RESTIC_PASSWORD."
        return 0
    fi

    info "Ghi thông tin kho lưu trữ vào /etc/restic.env..."
    umask 077
    cat > /etc/restic.env <<EOF
RESTIC_REPOSITORY=$BACKUP_REPO
RESTIC_PASSWORD=$RESTIC_PASSWORD
EOF
    chmod 600 /etc/restic.env
    SECRET_FILES+=("/etc/restic.env")

    # shellcheck disable=SC1091
    source /etc/restic.env
    restic init || warn "Kho đã được khởi tạo trước đó (bỏ qua lỗi)."

    info "Tạo kịch bản sao lưu hằng ngày..."
    cat > /usr/local/bin/backup.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail
source /etc/restic.env
restic backup $BACKUP_PATHS
restic forget --keep-daily 30 --keep-weekly 8 --keep-monthly 12 --prune
EOF
    chmod +x /usr/local/bin/backup.sh

    cat > /etc/systemd/system/restic-backup.service <<'EOF'
[Unit]
Description=Restick backup hằng ngày
[Service]
Type=oneshot
ExecStart=/usr/local/bin/backup.sh
EOF

    cat > /etc/systemd/system/restic-backup.timer <<'EOF'
[Unit]
Description=Chạy backup mỗi ngày lúc 02:00
[Timer]
OnCalendar=*-*-* 02:00:00
Persistent=true
[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable --now restic-backup.timer

    dpkg --get-selections > /etc/backup-package-list.txt

    rpt "### Giai đoạn 8 — Sao lưu và phục hồi dữ liệu"
    rpt "- Kho lưu trữ: \`$BACKUP_REPO\` (đã khởi tạo)."
    rpt "- Lịch chạy: hằng ngày lúc 02:00, giữ 30 ngày."
    rpt "- Phạm vi: \`$BACKUP_PATHS\`."
    rpt "- Lưu ý: chạy \`restic restore\` thử để xác nhận khả năng phục hồi."
}

# =============================================================================
#  GIAI ĐOẠN 9 — Giám sát và kiểm toán
# =============================================================================
phase_audit() {
    info "Cài đặt Lynis..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y lynis

    info "Tạo cơ chế cảnh báo dung lượng ổ đĩa..."
    cat > /usr/local/bin/disk-alert.sh <<EOF
#!/usr/bin/env bash
used=\$(df --output=pcent / | tail -n1 | tr -dc '0-9')
if [[ "\$used" -ge "$DISK_ALERT_THRESHOLD" ]]; then
    echo "CANH BAO: ổ đĩa / đã dùng \${used}% (ngưỡng $DISK_ALERT_THRESHOLD%)" >&2
    # Bổ sung gửi cảnh báo qua Telegram/Email tại đây khi cần.
fi
EOF
    chmod +x /usr/local/bin/disk-alert.sh

    cat > /etc/systemd/system/disk-alert.service <<'EOF'
[Unit]
Description=Kiểm tra dung lượng ổ đĩa
[Service]
Type=oneshot
ExecStart=/usr/local/bin/disk-alert.sh
EOF

    cat > /etc/systemd/system/disk-alert.timer <<'EOF'
[Unit]
Description=Chạy kiểm tra ổ đĩa mỗi 6 giờ
[Timer]
OnCalendar=*-*-* 00/6:00:00
Persistent=true
[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable --now disk-alert.timer

    rpt "### Giai đoạn 9 — Giám sát và kiểm toán"
    rpt "- Đã cài Lynis và tạo cảnh báo ổ đĩa mỗi 6 giờ (ngưỡng $DISK_ALERT_THRESHOLD%)."
    rpt "- Khuyến nghị đăng ký giám sát uptime bên ngoài (UptimeRobot, Cloudflare)."
}

# =============================================================================
#  NGHIỆM THU — Chạy các lệnh kiểm tra
# =============================================================================
phase_verify() {
    banner "Nghiệm thu — Danh mục kiểm tra"
    local v; v=""

    v+="## Kết quả nghiệm thu\n"
    v+="| Mã | Hạng mục | Kết quả |\n|---|---|---|\n"

    local out
    out="$(apt list --upgradable 2>/dev/null | grep -v '^Listing' | wc -l)"
    v+="| A1 | Gói chờ cập nhật | $([ "$out" -eq 0 ] && echo 'Đạt' || echo "$out gói chờ") |\n"

    out="$(sshd -T 2>/dev/null | grep -i '^permitrootlogin' | awk '{print $2}')"
    v+="| A2 | Chặn đăng nhập root | ${out:-'—'} |\n"

    out="$(sshd -T 2>/dev/null | grep -i '^passwordauthentication' | awk '{print $2}')"
    v+="| A3 | Tắt xác thực mật khẩu | ${out:-'—'} |\n"

    out="$(sshd -T 2>/dev/null | grep -i '^allowusers' | awk '{print $2}')"
    v+="| A4 | Giới hạn tài khoản SSH | ${out:-'—'} |\n"

    out="$(ufw status 2>/dev/null | head -n1)"
    v+="| A5 | Tường lửa UFW | ${out:-'—'} |\n"

    out="$(systemctl is-active fail2ban 2>/dev/null || echo 'chưa bật')"
    v+="| A6 | Fail2ban | ${out} |\n"

    out="$(grep -q 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null && echo 'Đã bật' || echo 'Chưa bật')"
    v+="| A7 | Tự động cập nhật bảo mật | ${out} |\n"

    out="$(swapon --show | wc -l)"
    v+="| A8 | Swap (trống = đúng với LXC/ZFS) | $([ "$out" -le 1 ] && echo 'Đạt' || echo 'Có swap') |\n"

    out="$(df -h /tmp | awk 'NR==2{print $1}')"
    v+="| A9 | /tmp dùng tmpfs | ${out} |\n"

    out="$(journalctl --disk-usage 2>/dev/null || echo 'không đọc được')"
    v+="| A10 | Dung lượng nhật ký | ${out} |\n"

    out="$(command -v tailscale &>/dev/null && tailscale status >/dev/null 2>&1 && echo 'Trực tuyến' || echo 'Chưa chạy')"
    v+="| A11 | Tailscale | ${out} |\n"

    out="$(systemctl is-active cloudflared 2>/dev/null || echo 'chưa bật')"
    v+="| A12 | Cloudflare Tunnel | ${out} |\n"

    out="$(systemctl list-timers 2>/dev/null | grep -q restic && echo 'Đã kích hoạt' || echo 'Chưa')"
    v+="| A13 | Lịch sao lưu | ${out} |\n"

    out="$(systemctl list-timers 2>/dev/null | grep -q disk-alert && echo 'Đã kích hoạt' || echo 'Chưa')"
    v+="| A16 | Giám sát ổ đĩa | ${out} |\n"

    printf '%b\n' "$v"
    rpt "$v"
}

# =============================================================================
#  XUẤT BÁO CÁO VÀ THU THẬP SECRET
# =============================================================================
write_reports() {
    banner "Xuất kết quả"
    mkdir -p "$OUT_DIR"

    # Báo cáo Markdown
    local md="$OUT_DIR/bao-cao-vps-hardening.md"
    {
        echo "# Báo cáo quá trình bảo mật VPS"
        echo
        echo "Ngày: $(date '+%d/%m/%Y %H:%M')"
        echo
        echo "Các giai đoạn đã chạy:"
        for p in "${PHASES_RUN[@]}"; do echo "- $p"; done
        echo
        printf '%b\n' "${REPORT_LINES[@]}"
    } > "$md"

    # Báo cáo HTML (tự sinh từ dòng Markdown)
    local html="$OUT_DIR/bao-cao-vps-hardening.html"
    local tmpbody; tmpbody="$(mktemp)"
    printf '%b\n' "${REPORT_LINES[@]}" > "$tmpbody"
    {
        cat <<'HEAD'
<!DOCTYPE html><html lang="vi"><head><meta charset="utf-8">
<title>Báo cáo bảo mật VPS</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;max-width:960px;margin:24px auto;padding:0 20px;color:#1f2430;line-height:1.6}
h1{color:#0D2D4F;border-bottom:2px solid #2F5597;padding-bottom:8px}
h2{color:#0D2D4F;margin-top:32px;border-top:1px solid #dfe5ec;padding-top:14px}
h3{color:#1F3864}
table{border-collapse:collapse;width:100%;margin:12px 0}
th,td{border:1px solid #cfd6e0;padding:6px 9px;text-align:left}
th{background:#eef2f8}
code{background:#f2f4f7;padding:1px 5px;border-radius:3px}
</style></head><body>
HEAD
        printf '<h1>Báo cáo quá trình bảo mật VPS</h1>\n<p>Ngày: %s</p>\n' "$(date '+%d/%m/%Y %H:%M')"
        for p in "${PHASES_RUN[@]}"; do printf '<p>• %s</p>\n' "$p"; done
        if command -v python3 &>/dev/null; then
            python3 - "$tmpbody" <<'PY'
import sys, html, re
lines = open(sys.argv[1], encoding='utf-8').read().split('\n')
def esc(s): return html.escape(s)
for ln in lines:
    if ln.startswith('### '): print('<h3>%s</h3>' % esc(ln[4:]))
    elif ln.startswith('## '): print('<h2>%s</h2>' % esc(ln[3:]))
    elif ln.startswith('|'): print('<p style="white-space:pre-wrap">%s</p>' % esc(ln))
    elif ln.startswith('- '): print('<p>• %s</p>' % esc(ln[2:]))
    elif ln.strip() == '': print('')
    else:
        s = re.sub(r'`([^`]*)`', r'<code>\1</code>', esc(ln))
        print('<p>%s</p>' % s)
PY
        else
            warn "Không có python3; báo cáo HTML chỉ chứa phần đầu."
        fi
        echo '</body></html>'
    } > "$html"
    rm -f "$tmpbody"

    # Thư mục chứa secret
    local secdir="$OUT_DIR/secret-files"
    mkdir -p "$secdir"
    chmod 700 "$secdir"
    for f in "${SECRET_FILES[@]}"; do
        if [[ -f "$f" ]]; then cp -p "$f" "$secdir/" 2>/dev/null || true; fi
    done
    cat > "$secdir/README-QUAN-TRONG.md" <<EOF
# Thư mục chứa tệp bí mật

Các tệp trong thư mục này chứa thông tin nhạy cảm (mật khẩu, khóa, token).
BẮT BUỘC:
- Lưu nơi an toàn, KHÔNG đưa lên kho mã nguồn công khai.
- Giới hạn quyền đọc: chmod 600.
- Xóa khỏi máy chủ nếu không còn cần lưu tại đây.

Danh sách tệp đã thu thập:
EOF
    for f in "${SECRET_FILES[@]}"; do
        [[ -f "$f" ]] && echo "- ${f##*/}  (nguồn: $f)" >> "$secdir/README-QUAN-TRONG.md"
    done

    ok "Báo cáo Markdown : $md"
    ok "Báo cáo HTML     : $html"
    ok "Thư mục secret   : $secdir"
}

# =============================================================================
#  HIỂN THỊ TRỢ GIÚP
# =============================================================================
show_help() {
    cat <<'EOF'
Cách dùng:  sudo bash vps-harden.sh [TÙY CHỌN]

Tùy chọn giai đoạn:
  --precheck       Giai đoạn 0 — Kiểm tra an toàn
  --base           Giai đoạn 1 — Hệ thống nền tảng
  --ssh            Giai đoạn 2 — Tài khoản và SSH
  --firewall       Giai đoạn 3 — Tường lửa UFW
  --protection     Giai đoạn 4 — Phòng vệ và cập nhật tự động
  --tailscale      Giai đoạn 5 — Mạng riêng từ xa
  --devtools       Giai đoạn 6 — Công cụ làm việc
  --tunnel         Giai đoạn 7 — Cloudflare Tunnel
  --backup         Giai đoạn 8 — Sao lưu dữ liệu
  --audit          Giai đoạn 9 — Giám sát và kiểm toán
  --verify         Chạy danh mục nghiệm thu (A1–A16)

Tùy chọn tổng hợp:
  --all            Chạy toàn bộ 10 giai đoạn
  --level L1|L2|L3 Giới hạn theo cấp độ bảo mật
  --help           Hiển thị trợ giúp này

Biến cấu hình (đặt trước khi chạy, hoặc sửa trong tệp):
  ADMIN_USER, PUB_KEY, LAN_SUBNET, HOSTNAME, TZ, TMP_SIZE,
  WITH_TAILSCALE, TS_AUTHKEY, CF_TUNNEL_TOKEN, CF_HOSTNAME, ORIGIN_PORT,
  BACKUP_REPO, RESTIC_PASSWORD, BACKUP_PATHS, DISK_ALERT_THRESHOLD, OUT_DIR
EOF
}

# =============================================================================
#  XỬ LÝ THAM SỐ DÒNG LỆNH
# =============================================================================
main() {
    # Cho phép xem trợ giúp mà không cần quyền root.
    for a in "$@"; do
        if [[ "$a" == "--help" || "$a" == "-h" ]]; then show_help; exit 0; fi
    done
    require_root
    if [[ $# -eq 0 ]]; then show_help; exit 0; fi

    local LEVEL=""
    local RUN_ALL=0
    local TASKS=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --help|-h) show_help; exit 0 ;;
            --all) RUN_ALL=1 ;;
            --level) LEVEL="${2:-}"; shift ;;
            --precheck|--base|--ssh|--firewall|--protection|--tailscale|--devtools|--tunnel|--backup|--audit|--verify)
                TASKS+=("${1#--}") ;;
            *) die "Không nhận diện được tùy chọn: $1 (dùng --help để xem hướng dẫn)" ;;
        esac
        shift
    done

    # Xác định danh sách giai đoạn theo cấp độ
    if [[ -n "$LEVEL" ]]; then
        case "$LEVEL" in
            L1) TASKS=(precheck base ssh firewall protection) ;;
            L2) TASKS=(precheck base ssh firewall protection tailscale devtools) ;;
            L3) TASKS=(precheck base ssh firewall protection tailscale devtools tunnel backup audit verify) ;;
            *) die "Cấp độ không hợp lệ: $LEVEL (chỉ nhận L1, L2, L3)" ;;
        esac
    elif [[ "$RUN_ALL" -eq 1 ]]; then
        TASKS=(precheck base ssh firewall protection tailscale devtools tunnel backup audit verify)
    fi

    [[ ${#TASKS[@]} -eq 0 ]] && die "Chưa chọn giai đoạn nào. Dùng --all hoặc liệt kê giai đoạn."

    # Chạy lần lượt từng giai đoạn
    for t in "${TASKS[@]}"; do
        case "$t" in
            precheck)    run_phase phase_precheck   "Giai đoạn 0 — Chuẩn bị và kiểm tra an toàn" ;;
            base)        run_phase phase_base       "Giai đoạn 1 — Thiết lập hệ thống nền tảng" ;;
            ssh)         run_phase phase_ssh        "Giai đoạn 2 — Quản lý tài khoản và siết chặt SSH" ;;
            firewall)    run_phase phase_firewall   "Giai đoạn 3 — Tường lửa cấp máy chủ (UFW)" ;;
            protection)  run_phase phase_protection "Giai đoạn 4 — Phòng vệ và cập nhật tự động" ;;
            tailscale)   run_phase phase_tailscale  "Giai đoạn 5 — Mạng riêng cho truy cập từ xa" ;;
            devtools)    run_phase phase_devtools   "Giai đoạn 6 — Công cụ làm việc và phát triển" ;;
            tunnel)      run_phase phase_tunnel     "Giai đoạn 7 — Công khai dịch vụ web" ;;
            backup)      run_phase phase_backup     "Giai đoạn 8 — Sao lưu và phục hồi dữ liệu" ;;
            audit)       run_phase phase_audit      "Giai đoạn 9 — Giám sát và kiểm toán" ;;
            verify)      phase_verify ;;
            *) die "Giai đoạn chưa biết: $t" ;;
        esac
    done

    write_reports
    banner "Hoàn tất toàn bộ quy trình"
    ok "Đã chạy xong ${#PHASES_RUN[@]} giai đoạn."
    ok "Kết quả nằm trong thư mục: $OUT_DIR"
}

main "$@"
