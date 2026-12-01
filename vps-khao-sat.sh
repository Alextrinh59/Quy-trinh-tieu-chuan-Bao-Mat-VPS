#!/usr/bin/env bash
# =============================================================================
#  vps-khao-sat.sh — Khảo sát hiện trạng bảo mật VPS (chỉ đọc, không thay đổi)
# -----------------------------------------------------------------------------
#  Mục đích: quét trạng thái bảo mật của một VPS đã hoạt động nhưng chưa áp
#            dụng quy chuẩn. Kết quả cho biết hạng mục nào đạt, hạng mục nào
#            còn thiếu, và khuyến nghị chạy lệnh bổ sung từ vps-harden.sh.
#
#  Cách chạy:
#     sudo bash vps-khao-sat.sh
#     sudo bash vps-khao-sat.sh --help
#
#  Kết quả xuất ra (trong $HOME/vps-khao-sat-ket-qua):
#     - bao-cao-khao-sat.md
#     - bao-cao-khao-sat.html
#
#  Mã hoá ký tự: UTF-8 (tiếng Việt có dấu).
# =============================================================================

set -uo pipefail

# ------------------------------ Cấu hình ------------------------------------
# Khi chạy bằng sudo, $HOME sẽ là /root; do đó lưu vào thư mục nhà của
# người gọi (SUDO_USER) để dễ tải về và tra cứu.
if [[ -n "${SUDO_USER:-}" ]]; then
    REAL_HOME="$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6)"
    OUT_DIR="${OUT_DIR:-${REAL_HOME:-$HOME}/vps-khao-sat-ket-qua}"
else
    OUT_DIR="${OUT_DIR:-$HOME/vps-khao-sat-ket-qua}"
fi

# ------------------------------ Màu in màn hình -----------------------------
C_RESET=$'\033[0m'
C_BOLD=$'\033[1m'
C_GREEN=$'\033[32m'
C_YELLOW=$'\033[33m'
C_RED=$'\033[31m'
C_CYAN=$'\033[36m'
C_GRAY=$'\033[90m'

# ------------------------------ Bộ đệm kết quả ------------------------------
declare -A R_STATUS    # id -> ĐẠT / THIẾU / N/A
declare -A R_DETAIL    # id -> chi tiết
declare -A R_ACTION    # id -> hành động khuyến nghị (cờ của vps-harden.sh)
R_ORDER=(os ssh firewall f2b auto disk tailscale tunnel backup monitor)

# Nhãn hiển thị cho từng hạng mục
declare -A ITEM_LABEL
ITEM_LABEL[os]="Hệ điều hành"
ITEM_LABEL[ssh]="Tài khoản & SSH"
ITEM_LABEL[firewall]="Tường lửa UFW"
ITEM_LABEL[f2b]="Fail2ban"
ITEM_LABEL[auto]="Tự cập nhật"
ITEM_LABEL[disk]="Kiểm soát dung lượng"
ITEM_LABEL[tailscale]="Tailscale"
ITEM_LABEL[tunnel]="Cloudflare Tunnel"
ITEM_LABEL[backup]="Sao lưu restic"
ITEM_LABEL[monitor]="Giám sát"

info()  { printf '%s[INFO ]%s %s\n' "$C_CYAN" "$C_RESET" "$*"; }
ok()    { printf '%s[ OK  ]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn()  { printf '%s[CANH ]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; }

# sudo nếu không phải root (chỉ dùng cho lệnh đọc cần quyền)
if [[ $EUID -eq 0 ]]; then SUDO=""; else SUDO="sudo"; fi

add_result() {
    local id="$1" status="$2" detail="$3" action="${4:-}"
    R_STATUS["$id"]="$status"
    R_DETAIL["$id"]="$detail"
    R_ACTION["$id"]="$action"
}

# =============================================================================
#  1. Hệ điều hành và ảo hóa
# =============================================================================
survey_os() {
    local pretty; pretty="$(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d '"')"
    local kernel; kernel="$(uname -r)"
    local virt; virt="$(systemd-detect-virt 2>/dev/null || echo 'không xác định')"
    local up; up="$(uptime -p 2>/dev/null || echo '—')"
    local cpu; cpu="$(nproc)"
    local ram; ram="$(free -h | awk '/Mem:/{print $2}')"
    local disk; disk="$(df -h / | awk 'NR==2{print $2" (dùng "$5")"}')"

    R_DETAIL["os"]="Hệ điều hành: ${pretty:-'—'} · Kernel: $kernel · Ảo hóa: $virt · CPU: $cpu · RAM: $ram · Ổ /: $disk · Hoạt động: $up"
    R_STATUS["os"]="ĐẠT"
    R_ACTION["os"]="--precheck"
}

# =============================================================================
#  2. Tài khoản và SSH
# =============================================================================
survey_ssh() {
    local pr pa au
    pr="$( $SUDO sshd -T 2>/dev/null | grep -i '^permitrootlogin' | awk '{print $2}' )"
    pa="$( $SUDO sshd -T 2>/dev/null | grep -i '^passwordauthentication' | awk '{print $2}' )"
    au="$( $SUDO sshd -T 2>/dev/null | grep -i '^allowusers' | awk '{$1=""; print $0}' | sed 's/^ *//' )"

    R_DETAIL["ssh"]="PermitRootLogin: ${pr:-'—'} · PasswordAuthentication: ${pa:-'—'} · AllowUsers: ${au:-'(trống)'}"
    if [[ "${pr,,}" == "no" && "${pa,,}" == "no" && -n "$au" ]]; then
        R_STATUS["ssh"]="ĐẠT"
    else
        R_STATUS["ssh"]="THIẾU"
    fi
    R_ACTION["ssh"]="--ssh"
}

# =============================================================================
#  3. Tường lửa UFW
# =============================================================================
survey_firewall() {
    local st; st="$($SUDO ufw status 2>/dev/null | head -n1 || echo 'chưa cài/chưa bật')"
    local rules; rules="$($SUDO ufw status 2>/dev/null | grep -c 'ALLOW' || true)"
    R_DETAIL["firewall"]="UFW: $st · Số quy tắc ALLOW: $rules"
    if [[ "$st" == *"active"* ]]; then
        R_STATUS["firewall"]="ĐẠT"
    else
        R_STATUS["firewall"]="THIẾU"
    fi
    R_ACTION["firewall"]="--firewall"
}

# =============================================================================
#  4. Fail2ban
# =============================================================================
survey_f2b() {
    local act; act="$(systemctl is-active fail2ban 2>/dev/null || echo 'chưa chạy')"
    local jail; jail="$($SUDO fail2ban-client status sshd 2>/dev/null | head -n1 || echo 'không có jail sshd')"
    R_DETAIL["f2b"]="Dịch vụ: $act · $jail"
    if [[ "$act" == "active" ]]; then
        R_STATUS["f2b"]="ĐẠT"
    else
        R_STATUS["f2b"]="THIẾU"
    fi
    R_ACTION["f2b"]="--protection"
}

# =============================================================================
#  5. Tự cập nhật bảo mật
# =============================================================================
survey_auto() {
    local f=/etc/apt/apt.conf.d/20auto-upgrades
    local up; up="$(grep -i 'Unattended-Upgrade' "$f" 2>/dev/null | tr -d ' ;' || echo 'chưa cấu hình')"
    R_DETAIL["auto"]="$up"
    if [[ "$up" == *'"1"'* ]]; then
        R_STATUS["auto"]="ĐẠT"
    else
        R_STATUS["auto"]="THIẾU"
    fi
    R_ACTION["auto"]="--protection"
}

# =============================================================================
#  6. Kiểm soát dung lượng (swap / tmpfs / nhật ký)
# =============================================================================
survey_disk() {
    local tmp; tmp="$(df -h /tmp 2>/dev/null | awk 'NR==2{print $1}')"
    local jrn; jrn="$(journalctl --disk-usage 2>/dev/null || echo 'không đọc được')"
    local swap; swap="$(swapon --show | grep -v NAME | wc -l)"
    local note=""
    R_DETAIL["disk"]="/tmp: ${tmp:-'—'} · Nhật ký: $jrn · Swap: $swap phân vùng"
    if [[ "$tmp" == "tmpfs" ]]; then
        R_STATUS["disk"]="ĐẠT"
    else
        R_STATUS["disk"]="THIẾU"
        note=" (chưa đưa /tmp về tmpfs)"
    fi
    R_ACTION["disk"]="--base"
    R_DETAIL["disk"]+="$note"
}

# =============================================================================
#  7. Tailscale
# =============================================================================
survey_tailscale() {
    if command -v tailscale &>/dev/null; then
        if tailscale status &>/dev/null; then
            R_STATUS["tailscale"]="ĐẠT"
            R_DETAIL["tailscale"]="Tailscale đã cài và đang trực tuyến."
        else
            R_STATUS["tailscale"]="THIẾU"
            R_DETAIL["tailscale"]="Tailscale đã cài nhưng chưa kết nối (chạy: tailscale up --ssh)."
        fi
    else
        R_STATUS["tailscale"]="THIẾU"
        R_DETAIL["tailscale"]="Chưa cài Tailscale."
    fi
    R_ACTION["tailscale"]="--tailscale"
}

# =============================================================================
#  8. Cloudflare Tunnel
# =============================================================================
survey_tunnel() {
    local act; act="$(systemctl is-active cloudflared 2>/dev/null || echo 'chưa chạy')"
    if command -v cloudflared &>/dev/null; then
        if [[ "$act" == "active" ]]; then
            R_STATUS["tunnel"]="ĐẠT"
            R_DETAIL["tunnel"]="cloudflared đã cài và dịch vụ đang chạy."
        else
            R_STATUS["tunnel"]="THIẾU"
            R_DETAIL["tunnel"]="cloudflared đã cài nhưng dịch vụ chưa chạy."
        fi
    else
        R_STATUS["tunnel"]="THIẾU"
        R_DETAIL["tunnel"]="Chưa cài cloudflared."
    fi
    R_ACTION["tunnel"]="--tunnel"
}

# =============================================================================
#  9. Sao lưu dữ liệu (restic)
# =============================================================================
survey_backup() {
    local installed="không"; command -v restic &>/dev/null && installed="có"
    local env="không"; [[ -f /etc/restic.env ]] && env="có"
    local timer="không"; systemctl list-timers 2>/dev/null | grep -q restic && timer="có"
    R_DETAIL["backup"]="restic: $installed · /etc/restic.env: $env · lịch chạy: $timer"
    if [[ "$installed" == "có" && "$env" == "có" && "$timer" == "có" ]]; then
        R_STATUS["backup"]="ĐẠT"
    else
        R_STATUS["backup"]="THIẾU"
    fi
    R_ACTION["backup"]="--backup"
}

# =============================================================================
#  10. Giám sát và kiểm toán
# =============================================================================
survey_monitor() {
    local lynis="không"; command -v lynis &>/dev/null && lynis="có"
    local timer="không"; systemctl list-timers 2>/dev/null | grep -q disk-alert && timer="có"
    R_DETAIL["monitor"]="lynis: $lynis · cảnh báo ổ đĩa: $timer"
    if [[ "$lynis" == "có" || "$timer" == "có" ]]; then
        R_STATUS["monitor"]="ĐẠT"
    else
        R_STATUS["monitor"]="THIẾU"
    fi
    R_ACTION["monitor"]="--audit"
}

# =============================================================================
#  In bảng kết quả ra màn hình
# =============================================================================
print_table() {
    printf '\n%s\n' "$C_BOLD===== KẾT QUẢ KHẢO SÁT ====="
    printf '%-4s %-22s %-8s %s\n' "STT" "Hạng mục" "Trạng thái" "Chi tiết"
    printf '%s\n' "$C_RESET"
    local i=1
    for id in "${R_ORDER[@]}"; do
        local st="${R_STATUS[$id]}"
        local color="$C_GREEN"
        [[ "$st" == "THIẾU" ]] && color="$C_RED"
        [[ "$st" == "N/A" ]] && color="$C_GRAY"
        printf '%-4s %-22s %s%-8s%s %s\n' "$i" "${ITEM_LABEL[$id]}" "$color" "$st" "$C_RESET" "${R_DETAIL[$id]}"
        i=$((i+1))
    done
    printf '\n'
}

# =============================================================================
#  Tổng hợp khuyến nghị
# =============================================================================
recommend() {
    local missing=()
    for id in "${R_ORDER[@]}"; do
        [[ "${R_STATUS[$id]}" == "THIẾU" ]] && missing+=("$id")
    done

    printf '%s\n' "$C_BOLD===== TỔNG HỢP VÀ KHUYẾN NGHỊ =====$C_RESET"
    local total=${#R_ORDER[@]}
    local pass=0; for id in "${R_ORDER[@]}"; do [[ "${R_STATUS[$id]}" == "ĐẠT" ]] && pass=$((pass+1)); done
    printf 'Đạt %d/%d hạng mục.\n' "$pass" "$total"

    if [[ ${#missing[@]} -eq 0 ]]; then
        ok "Máy chủ đã đạt các hạng mục bảo mật cơ bản."
    else
        warn "Các hạng mục còn thiếu:"
        local flags=()
        for id in "${missing[@]}"; do
            printf '  - %s: %s\n' "${ITEM_LABEL[$id]}" "${R_DETAIL[$id]}"
            local f="${R_ACTION[$id]}"
            if [[ -n "$f" ]]; then
                printf '    → sudo bash vps-harden.sh %s\n' "$f"
                [[ " ${flags[*]} " != *" $f "* ]] && flags+=("$f")
            fi
        done
        printf '\nĐề xuất chạy gộp:\n  sudo bash vps-harden.sh %s\n' "${flags[*]}"
    fi
}

# =============================================================================
#  Xuất báo cáo Markdown + HTML
# =============================================================================
write_report() {
    mkdir -p "$OUT_DIR"
    local md="$OUT_DIR/bao-cao-khao-sat.md"
    local html="$OUT_DIR/bao-cao-khao-sat.html"
    local date_str; date_str="$(date '+%d/%m/%Y %H:%M')"

    # Markdown
    {
        echo "# Báo cáo khảo sát hiện trạng bảo mật VPS"
        echo
        echo "Ngày: $date_str"
        echo
        echo "## 1. Thông tin hệ thống"
        echo
        echo "${R_DETAIL[os]}"
        echo
        echo "## 2. Kết quả khảo sát"
        echo
        echo "| STT | Hạng mục | Trạng thái | Chi tiết |"
        echo "|:---:|:---|:---:|:---|"
        local i=1
        for id in "${R_ORDER[@]}"; do
            echo "| $i | ${ITEM_LABEL[$id]} | ${R_STATUS[$id]} | ${R_DETAIL[$id]} |"
            i=$((i+1))
        done
        echo
        echo "## 3. Khuyến nghị"
        echo
    } > "$md"

    # Ghi phần khuyến nghị vào md
    {
        local pass=0; for id in "${R_ORDER[@]}"; do [[ "${R_STATUS[$id]}" == "ĐẠT" ]] && pass=$((pass+1)); done
        echo "Đạt $pass/${#R_ORDER[@]} hạng mục."
        echo
        for id in "${R_ORDER[@]}"; do
            if [[ "${R_STATUS[$id]}" == "THIẾU" ]]; then
                echo "- **${ITEM_LABEL[$id]}**: chưa đạt → \`sudo bash vps-harden.sh ${R_ACTION[$id]}\`"
            fi
        done
        echo
        local flags=()
        for id in "${R_ORDER[@]}"; do
            [[ "${R_STATUS[$id]}" == "THIẾU" ]] && flags+=("${R_ACTION[$id]}")
        done
        local uniq; uniq=($(printf '%s\n' "${flags[@]}" | sort -u))
        if [[ ${#uniq[@]} -gt 0 ]]; then
            echo "Có thể gộp trong một lệnh:"
            echo
            echo '```'
            echo "sudo bash vps-harden.sh ${uniq[*]}"
            echo '```'
        fi
    } >> "$md"

    # HTML
    {
        cat <<'HEAD'
<!DOCTYPE html><html lang="vi"><head><meta charset="utf-8">
<title>Báo cáo khảo sát bảo mật VPS</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;max-width:960px;margin:24px auto;padding:0 20px;color:#1f2430;line-height:1.6}
h1{color:#0D2D4F;border-bottom:2px solid #2F5597;padding-bottom:8px}
h2{color:#0D2D4F;margin-top:28px}
table{border-collapse:collapse;width:100%;margin:12px 0}
th,td{border:1px solid #cfd6e0;padding:6px 9px;text-align:left}
th{background:#eef2f8}
.DAT{color:#1e7b34;font-weight:600}.THIEU{color:#c00000;font-weight:600}
code{background:#f2f4f7;padding:1px 5px;border-radius:3px}
</style></head><body>
HEAD
        printf '<h1>Báo cáo khảo sát hiện trạng bảo mật VPS</h1>\n<p>Ngày: %s</p>\n' "$date_str"
        echo '<h2>1. Thông tin hệ thống</h2>'
        printf '<p>%s</p>\n' "${R_DETAIL[os]}"
        echo '<h2>2. Kết quả khảo sát</h2><table><tr><th>STT</th><th>Hạng mục</th><th>Trạng thái</th><th>Chi tiết</th></tr>'
        local i=1
        for id in "${R_ORDER[@]}"; do
            local st="${R_STATUS[$id]}"
            local cls; cls="DAT"; [[ "$st" == "THIẾU" ]] && cls="THIEU"
            printf '<tr><td>%d</td><td>%s</td><td class="%s">%s</td><td>%s</td></tr>\n' "$i" "${ITEM_LABEL[$id]}" "$cls" "$st" "${R_DETAIL[$id]}"
            i=$((i+1))
        done
        echo '</table>'
        echo '<h2>3. Khuyến nghị</h2>'
        local pass=0; for id in "${R_ORDER[@]}"; do [[ "${R_STATUS[$id]}" == "ĐẠT" ]] && pass=$((pass+1)); done
        printf '<p>Đạt %d/%d hạng mục.</p>\n' "$pass" "${#R_ORDER[@]}"
        for id in "${R_ORDER[@]}"; do
            if [[ "${R_STATUS[$id]}" == "THIẾU" ]]; then
                printf '<p>• <strong>%s</strong>: chưa đạt → <code>sudo bash vps-harden.sh %s</code></p>\n' "${ITEM_LABEL[$id]}" "${R_ACTION[$id]}"
            fi
        done
        local flags=(); for id in "${R_ORDER[@]}"; do [[ "${R_STATUS[$id]}" == "THIẾU" ]] && flags+=("${R_ACTION[$id]}"); done
        local uniq; uniq=($(printf '%s\n' "${flags[@]}" | sort -u))
        if [[ ${#uniq[@]} -gt 0 ]]; then
            printf '<p>Có thể gộp trong một lệnh: <code>sudo bash vps-harden.sh %s</code></p>\n' "${uniq[*]}"
        fi
        echo '</body></html>'
    } > "$html"

    ok "Báo cáo Markdown: $md"
    ok "Báo cáo HTML    : $html"
}

# =============================================================================
#  Trợ giúp
# =============================================================================
show_help() {
    cat <<'EOF'
Cách dùng:  sudo bash vps-khao-sat.sh

Khảo sát hiện trạng bảo mật VPS (chỉ đọc, không thay đổi hệ thống).
Kết quả in ra màn hình và xuất báo cáo Markdown + HTML.

Biến cấu hình:
  OUT_DIR   Nơi lưu báo cáo (mặc định: ~/vps-khao-sat-ket-qua)
EOF
}

# =============================================================================
#  Chương trình chính
# =============================================================================
main() {
    for a in "$@"; do
        [[ "$a" == "--help" || "$a" == "-h" ]] && { show_help; exit 0; }
    done

    banner_line() { printf '%s\n' "$C_BOLD$1$C_RESET"; }
    banner_line "================================================================"
    banner_line "  KHẢO SÁT HIỆN TRẠNG BẢO MẬT VPS"
    banner_line "================================================================"
    if [[ $EUID -ne 0 ]]; then
        warn "Đang chạy KHÔNG có quyền root. Một số hạng mục (SSH, UFW, Fail2ban, restic.env) có thể không đọc được và bị đánh dấu THIẾU sai."
        warn "Nên chạy bằng: sudo bash vps-khao-sat.sh"
    fi
    info "Bắt đầu quét các hạng mục (chỉ đọc)..."

    survey_os
    survey_ssh
    survey_firewall
    survey_f2b
    survey_auto
    survey_disk
    survey_tailscale
    survey_tunnel
    survey_backup
    survey_monitor

    print_table
    recommend
    write_report

    banner_line "================================================================"
    ok "Khảo sát hoàn tất. Báo cáo lưu tại: $OUT_DIR"
}

main "$@"
