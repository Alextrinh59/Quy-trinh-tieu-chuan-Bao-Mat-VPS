#!/usr/bin/env bash
# =============================================================================
#  vps-harden.sh — Bộ script bảo mật VPS 3 giai đoạn (bản gọn 2.0)
# -----------------------------------------------------------------------------
#  Phạm vi: chỉ 3 việc cốt lõi, dùng để lồng vào script tạo VPS tự động.
#    1. Tài khoản & SSH — tạo quản trị viên, key-only, khóa root, CHẶN SSH THEO IP
#    2. Tường lửa UFW — mặc định từ chối, chỉ cho phép dải mạng công ty
#    3. Fail2ban — chặn IP dò mật khẩu, đồng bộ với UFW
#  Kết thúc: xuất báo cáo Markdown + HTML và thư mục secret-files.
#
#  Cách chạy:
#     sudo bash vps-harden.sh --all
#     sudo bash vps-harden.sh --ssh --firewall --fail2ban
#     sudo bash vps-harden.sh --help
# =============================================================================

set -euo pipefail

# ------------------------------ Biến cấu hình -------------------------------
ADMIN_USER="${ADMIN_USER:-admin_ops}"                 # Tài khoản quản trị
PUB_KEY="${PUB_KEY:-}"                                # Nội dung khóa công khai (bắt buộc cho --ssh)
ALLOW_SSH_IPS="${ALLOW_SSH_IPS:-192.168.1.0/24}"      # Danh sách IP/CIDR được phép SSH (cách nhau dấu phẩy)
LAN_SUBNET="${LAN_SUBNET:-192.168.1.0/24}"            # Dải mạng nội bộ cho UFW
DEV_PORTS="${DEV_PORTS:-}"                            # Cổng ứng dụng cho phép (tuỳ chọn; trống = cả dải)
F2B_MAXRETRY="${F2B_MAXRETRY:-5}"                     # Số lần sai tối đa trước khi chặn
OUT_DIR="${OUT_DIR:-/root/vps-hardening-ket-qua}"     # Nơi xuất báo cáo + secret

# ------------------------------ Màu in màn hình -----------------------------
C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'
C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_RED=$'\033[31m'; C_CYAN=$'\033[36m'

REPORT_LINES=()
SECRET_FILES=()
PHASES_RUN=()

info() { printf '%s[INFO ]%s %s\n' "$C_CYAN" "$C_RESET" "$*"; }
ok()   { printf '%s[ OK  ]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%s[CANH ]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
err()  { printf '%s[ LOI ]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()  { err "$*"; exit 1; }

rpt() { REPORT_LINES+=("$1"); }

banner() {
    local title="$1"
    local width=78
    local line; printf -v line '%*s' "$width" ''; line=${line// /=}
    printf '\n%s\n' "$C_BOLD$line$C_RESET"
    printf '%s\n' "$C_BOLD# $title$C_RESET"
    printf '%s\n%s\n\n' "$C_BOLD$line$C_RESET" "$C_RESET"
    rpt ""
    rpt "## $title"
}

require_root() {
    if [[ $EUID -ne 0 ]]; then
        die "Phải chạy bằng quyền root. Ví dụ: sudo bash vps-harden.sh --all"
    fi
}

# Dựng pattern cho 'Match Address' từ danh sách IP/CIDR: *,!ip1,!ip2
build_ssh_address_pattern() {
    local pattern="*"
    local IFS=','
    local n
    for n in $ALLOW_SSH_IPS; do
        n="$(echo "$n" | tr -d ' ')"
        [[ -n "$n" ]] && pattern="${pattern},!${n}"
    done
    echo "$pattern"
}

# =============================================================================
#  GIAI ĐOẠN 1 — Tài khoản & SSH (chặn truy cập theo IP)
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

    local pattern; pattern="$(build_ssh_address_pattern)"
    info "Ghi cấu hình SSH: key-only, khóa root, chặn theo IP ($ALLOW_SSH_IPS)..."
    cat > /etc/ssh/sshd_config.d/00-hardening.conf <<EOF
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
X11Forwarding no
AllowUsers $ADMIN_USER

# Chỉ cho phép SSH từ các IP/CIDR đã khai báo. Mọi địa chỉ khác bị từ chối.
Match Address $pattern
    DenyUsers *
Match all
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
    passwd -l root >/dev/null 2>&1 || warn "Không khóa được mật khẩu root."

    ok "Giai đoạn 1 xong: tài khoản $ADMIN_USER, SSH key-only, chỉ nhận từ $ALLOW_SSH_IPS."
    warn "QUAN TRỌNG: mở phiên mới đăng nhập bằng khóa và thử lại trước khi đóng phiên hiện tại."

    rpt "### Giai đoạn 1 — Tài khoản & SSH"
    rpt "- Tài khoản quản trị: \`$ADMIN_USER\` (nhóm sudo)."
    rpt "- SSH: chỉ dùng key, đã khóa \`root\`."
    rpt "- Chặn SSH theo IP: chỉ cho phép \`$ALLOW_SSH_IPS\`."
}

# =============================================================================
#  GIAI ĐOẠN 2 — Tường lửa UFW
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

    info "Kích hoạt tường lửa..."
    ufw --force enable

    ok "Giai đoạn 2 xong: UFW active, chỉ cho phép từ $LAN_SUBNET."

    rpt "### Giai đoạn 2 — Tường lửa UFW"
    rpt "- Chính sách: từ chối chiều đến, cho phép chiều đi."
    rpt "- Cho phép dải mạng nội bộ: \`$LAN_SUBNET\`."
    rpt "- Trạng thái: \`$(ufw status | head -n1)\`"
}

# =============================================================================
#  GIAI ĐOẠN 3 — Fail2ban
# =============================================================================
phase_fail2ban() {
    info "Cài đặt Fail2ban nếu chưa có..."
    if ! command -v fail2ban-client &>/dev/null; then
        DEBIAN_FRONTEND=noninteractive apt-get update -y >/dev/null
        DEBIAN_FRONTEND=noninteractive apt-get install -y fail2ban
    fi

    info "Ghi cấu hình Fail2ban (đồng bộ chặn vào UFW)..."
    cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
banaction = ufw

[sshd]
enabled = true
maxretry = $F2B_MAXRETRY
EOF

    info "Bật dịch vụ Fail2ban..."
    systemctl enable --now fail2ban
    systemctl restart fail2ban

    ok "Giai đoạn 3 xong: Fail2ban active, jail sshd, tối đa $F2B_MAXRETRY lần sai."

    rpt "### Giai đoạn 3 — Fail2ban"
    rpt "- Jail \`sshd\`: tối đa $F2B_MAXRETRY lần sai, đồng bộ chặn vào UFW."
    rpt "- Trạng thái: \`$(systemctl is-active fail2ban 2>/dev/null || echo 'không rõ')\`"
}

# =============================================================================
#  XUẤT BÁO CÁO + THƯ MỤC SECRET
# =============================================================================
write_reports() {
    mkdir -p "$OUT_DIR"
    local md="$OUT_DIR/bao-cao-vps-hardening.md"
    local html="$OUT_DIR/bao-cao-vps-hardening.html"
    local date_str; date_str="$(date '+%d/%m/%Y %H:%M')"

    {
        echo "# Báo cáo quá trình bảo mật VPS"
        echo
        echo "Ngày: $date_str"
        echo
        echo "Các giai đoạn đã chạy:"
        for p in "${PHASES_RUN[@]}"; do echo "- $p"; done
        echo
        printf '%b\n' "${REPORT_LINES[@]}"
    } > "$md"

    {
        cat <<'HEAD'
<!DOCTYPE html><html lang="vi"><head><meta charset="utf-8">
<title>Báo cáo bảo mật VPS</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;max-width:960px;margin:24px auto;padding:0 20px;color:#1f2430;line-height:1.6}
h1{color:#0D2D4F;border-bottom:2px solid #2F5597;padding-bottom:8px}
h2{color:#0D2D4F;margin-top:32px;border-top:1px solid #dfe5ec;padding-top:14px}
h3{color:#1F3864}
code{background:#f2f4f7;padding:1px 5px;border-radius:3px}
</style></head><body>
HEAD
        printf '<h1>Báo cáo quá trình bảo mật VPS</h1>\n<p>Ngày: %s</p>\n' "$date_str"
        echo '<p>Các giai đoạn đã chạy:</p><ul>'
        for p in "${PHASES_RUN[@]}"; do printf '<li>%s</li>\n' "$p"; done
        echo '</ul>'
        printf '%b\n' "${REPORT_LINES[@]}" | while IFS= read -r ln; do
            case "$ln" in
                "### "*) printf '<h3>%s</h3>\n' "${ln#\#\#\# }" ;;
                "## "*)  printf '<h2>%s</h2>\n'  "${ln#\#\# }" ;;
                "- "*)   printf '<p>• %s</p>\n'  "${ln#- }" ;;
                "")      echo ;;
                *)       printf '<p>%s</p>\n'  "$ln" ;;
            esac
        done
        echo '</body></html>'
    } > "$html"

    # Thư mục secret
    local secdir="$OUT_DIR/secret-files"
    mkdir -p "$secdir"; chmod 700 "$secdir"
    for f in "${SECRET_FILES[@]}"; do [[ -f "$f" ]] && cp -p "$f" "$secdir/" 2>/dev/null || true; done
    cat > "$secdir/README-QUAN-TRONG.md" <<'EOF'
# Thư mục chứa tệp bí mật

Các tệp trong thư mục này chứa thông tin nhạy cảm. Không đưa lên kho mã nguồn công khai.
EOF

    ok "Báo cáo Markdown : $md"
    ok "Báo cáo HTML     : $html"
    ok "Thư mục secret   : $secdir"
}

# =============================================================================
#  TRỢ GIÚP
# =============================================================================
show_help() {
    cat <<'EOF'
Cách dùng:  sudo bash vps-harden.sh [TÙY CHỌN]

Ba giai đoạn:
  --ssh        Giai đoạn 1 — Tài khoản & SSH (key-only, khóa root, chặn theo IP)
  --firewall   Giai đoạn 2 — Tường lửa UFW (chỉ dải mạng công ty)
  --fail2ban   Giai đoạn 3 — Fail2ban (jail sshd, đồng bộ UFW)

Tổng hợp:
  --all        Chạy cả ba giai đoạn theo thứ tự
  --help       Hiển thị trợ giúp

Biến cấu hình (export trước khi chạy):
  ADMIN_USER      Tài khoản quản trị              (mặc định: admin_ops)
  PUB_KEY         Khóa công khai (bắt buộc --ssh)  (ví dụ: "ssh-ed25519 AAAA...")
  ALLOW_SSH_IPS   IP/CIDR được phép SSH, cách nhau dấu phẩy (mặc định: 192.168.1.0/24)
  LAN_SUBNET      Dải mạng nội bộ cho UFW         (mặc định: 192.168.1.0/24)
  DEV_PORTS       Cổng ứng dụng cho phép (tuỳ chọn, ví dụ: 22,3000,8080)
  F2B_MAXRETRY    Số lần sai tối đa trước khi chặn (mặc định: 5)
  OUT_DIR         Nơi xuất báo cáo + secret       (mặc định: /root/vps-hardening-ket-qua)
EOF
}

# =============================================================================
#  ĐIỀU PHỐI
# =============================================================================
main() {
    for a in "$@"; do
        if [[ "$a" == "--help" || "$a" == "-h" ]]; then show_help; exit 0; fi
    done
    require_root
    if [[ $# -eq 0 ]]; then show_help; exit 0; fi

    local RUN_ALL=0
    local TASKS=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --all) RUN_ALL=1 ;;
            --ssh|--firewall|--fail2ban) TASKS+=("${1#--}") ;;
            *) die "Không nhận diện được tùy chọn: $1 (dùng --help để xem hướng dẫn)" ;;
        esac
        shift
    done

    if [[ "$RUN_ALL" -eq 1 || ${#TASKS[@]} -eq 0 ]]; then
        TASKS=(ssh firewall fail2ban)
    fi

    for t in "${TASKS[@]}"; do
        case "$t" in
            ssh)
                banner "Giai đoạn 1 — Tài khoản & SSH (chặn theo IP)"
                phase_ssh
                PHASES_RUN+=("Giai đoạn 1 — Tài khoản & SSH")
                ok "Hoàn tất giai đoạn 1. Chuyển sang giai đoạn kế tiếp."
                rpt ""
                ;;
            firewall)
                banner "Giai đoạn 2 — Tường lửa UFW"
                phase_firewall
                PHASES_RUN+=("Giai đoạn 2 — Tường lửa UFW")
                ok "Hoàn tất giai đoạn 2. Chuyển sang giai đoạn kế tiếp."
                rpt ""
                ;;
            fail2ban)
                banner "Giai đoạn 3 — Fail2ban"
                phase_fail2ban
                PHASES_RUN+=("Giai đoạn 3 — Fail2ban")
                ok "Hoàn tất giai đoạn 3."
                rpt ""
                ;;
        esac
    done

    banner "Xuất kết quả"
    write_reports

    banner "Hoàn tất toàn bộ quy trình"
    ok "Đã chạy xong ${#PHASES_RUN[@]} giai đoạn."
    ok "Kết quả nằm trong thư mục: $OUT_DIR"
}

main "$@"
