# QUY TRÌNH TIÊU CHUẨN BẢO MẬT MÁY CHỦ VPS

**Phiên bản 2.0** · Đề xuất chuẩn hóa quy trình bảo mật cho máy chủ ảo của GLAC

| Hạng mục | Nội dung |
| :--- | :--- |
| Người yêu cầu | Anh Tony — Director Consulting |
| Người thực hiện | Alex — Intern IT |
| Người xem và đánh giá | Anh Tony — Director Consulting & Anh David — IT |
| Phạm vi | 10 giai đoạn, 3 cấp độ bảo mật L1–L3 |
| Phương pháp | Đối chiếu quy trình bảo mật của levelsio và video thực nghiệm của ByteGrad với điều kiện thực tế của công ty: máy chủ nội bộ, không có IP công khai, chạy trên LXC/ZFS |
| Nguồn tham chiếu | https://youtu.be/SZX1mZiJWPA — do anh Tony cung cấp |

**Giới thiệu báo cáo**

- Báo cáo xuất phát từ một thực tế: máy chủ vừa khởi tạo mở toàn bộ cổng kết nối và dùng mật khẩu `root` mặc định, nên bị quét và thử mật khẩu tự động chỉ trong vài phút.
- Mỗi giai đoạn nêu rõ bốn thứ: mục đích, các bước thực hiện, lệnh kiểm tra và kết quả mong đợi. Không có bước nào thiếu lệnh kiểm tra.
- Toàn bộ công cụ đều có sẵn hoặc miễn phí: UFW, Fail2ban, Unattended-Upgrades, Tailscale, Cloudflare Tunnel, restic.
- Báo cáo giữ nguyên phần lõi của quy trình tham chiếu và bổ sung phần vận hành còn thiếu: sao lưu, giám sát và quy trình ứng phó sự cố.
- Cấu trúc báo cáo gồm tám phần. Các giai đoạn ở Phần 4 được chia thành khối độc lập để đóng gói thành một tệp script duy nhất (`vps-harden.sh`), trong đó mỗi tham số gọi đúng một giai đoạn. Mã nguồn script và hướng dẫn sử dụng được đóng gói trong hai tệp riêng, phát hành kèm báo cáo này.

---

## 1. Tổng quan

### 1.1 Kiến trúc tổng quan

Hệ thống có ba nhóm truy cập: một đường dành cho quản trị, một đường dành cho khách hàng và một đường bị chặn.

<p align="center">
  <img width="1400" alt="Kiến trúc tổng quan" src="diagrams/10-kien-truc-tong-quan.png" />
</p>

**Sơ đồ 1.1: Ba nhóm truy cập của hệ thống.**

- **Nhóm 1 — Developer.** Quản trị viên vào máy chủ từ máy tính hoặc điện thoại qua Tailscale, sau đó dùng SSH. Công việc chạy trong một phiên tmux duy nhất nên đổi thiết bị vẫn tiếp tục được. Mã nguồn đồng bộ với Git host để lưu lịch sử phiên bản.
- **Nhóm 2 — Visitors.** Người dùng cuối vào website qua tên miền và Cloudflare. Lưu lượng đi vào máy chủ theo chiều ngược của Cloudflare Tunnel, không mở cổng nào trên tường lửa.
- **Nhóm 3 — Other access.** Mọi truy cập trực tiếp bằng địa chỉ IP công khai đều bị chặn. Đây là nhóm không được phép tồn tại trong thiết kế.

Hai đường hợp lệ đi theo hai cơ chế khác nhau. Đường quản trị dùng Tailscale: máy cá nhân và điện thoại cùng nằm trong một mạng riêng ảo, từ đó SSH vào máy chủ. Đường khách hàng dùng Cloudflare: tên miền trỏ về Cloudflare, Cloudflare chuyển tiếp vào máy chủ qua đường hầm chiều ra hoặc qua gateway của công ty. Cả hai đường đều không mở cổng inbound trên tường lửa.

<p align="center">
  <img width="1400" alt="Vị trí các thành phần" src="diagrams/09-tong-quan.png" />
</p>

**Sơ đồ 1.2: Vị trí các thành phần trong hạ tầng công ty.**

| Thành phần | Vị trí | Vai trò |
| :--- | :--- | :--- |
| Máy cá nhân | Máy trạm của quản trị viên, trong mạng nội bộ | Giữ khóa SSH riêng, là điểm khởi đầu của mọi kết nối quản trị |
| VPS1 — máy chủ nội bộ | Máy chủ Proxmox nội bộ của công ty | Chạy website, ứng dụng và cơ sở dữ liệu của khách hàng |
| VPS2 — máy chủ sao lưu | Hạ tầng công ty, chưa được cấp quyền | Lưu bản sao mã nguồn |
| Synology | Hạ tầng công ty, chưa được cấp quyền | Lưu bản sao cơ sở dữ liệu |
| Cloudflare và gateway | Internet và gateway của công ty | Cấp chứng TLS, chống tấn công từ chối dịch vụ, che địa chỉ máy chủ gốc |

Máy chủ chính nằm trong mạng nội bộ nên không có địa chỉ IP công khai. Máy chủ sao lưu và Synology nằm trong hạ tầng của công ty nhưng chưa được cấp quyền sử dụng. Video tham chiếu không có sơ đồ tổng quan; hai sơ đồ trên do người thực hiện vẽ.

### 1.2 Bốn mục tiêu của quy trình

Bốn mục tiêu dưới đây xuất phát từ ba điểm yếu của một máy chủ mới: đường đăng nhập mở, dịch vụ chạy phiên bản cũ và không có bản sao dữ liệu. Điểm chung của cả bốn là giảm số cách để kẻ tấn công tiếp cận máy chủ, đồng thời giảm thiệt hại khi sự cố xảy ra.

1. **Đóng các đường vào không cần thiết.** Chỉ còn một đường đăng nhập duy nhất bằng khóa SSH, từ một tài khoản được đặt tên cụ thể. Tài khoản `root` và xác thực bằng mật khẩu bị vô hiệu hóa.
2. **Giới hạn phạm vi truy cập.** Tường lửa chỉ cho phép dải mạng nội bộ của công ty. Website khách hàng ra Internet qua Cloudflare Tunnel, không mở cổng inbound.
3. **Bù đắp lỗ hổng phần mềm.** Hệ điều hành và các ứng dụng web tự động nhận bản vá bảo mật. Đây là nhóm rủi ro lớn nhất trong thực tế vì phần lớn lỗ hổng bị khai thác đều đã có bản vá.
4. **Bảo toàn dữ liệu.** Mã nguồn và cơ sở dữ liệu khách hàng có bản sao mã hóa nằm ngoài máy chủ, và bản sao đó đã được khôi phục thử.

### 1.3 Bốn nguyên tắc về thứ tự thực hiện

Cấu hình đúng nhưng sai trình tự vẫn dẫn đến mất quyền truy cập. Bốn nguyên tắc dưới đây là điều kiện bắt buộc, không phải khuyến nghị.

<p align="center">
  <img width="620" alt="Bốn nguyên tắc về thứ tự" src="diagrams/01-quy-tac-vang.png" />
</p>

**Sơ đồ 1.3: Bốn nguyên tắc thứ tự và hệ quả khi làm sai.**

1. Cấu hình SSH Key thành công, sau đó mới tắt xác thực bằng mật khẩu.
2. Mở cổng SSH trên tường lửa, sau đó mới kích hoạt tường lửa.
3. Xác nhận tài khoản quản trị đăng nhập và dùng được `sudo`, sau đó mới khóa tài khoản `root`.
4. Kiểm soát dung lượng của mọi dữ liệu phát sinh: nhật ký, bộ nhớ tạm và bản sao lưu cục bộ.

Ba quy tắc an toàn áp dụng trong toàn bộ quá trình: giữ sẵn console dự phòng; duy trì hai phiên kết nối khi thay đổi cấu hình truy cập; và kiểm chứng mọi thay đổi trên một cửa sổ terminal mới.

<p align="center">
  <img width="1200" height="630" alt="Quy tắc an toàn bắt buộc" src="https://github.com/user-attachments/assets/a113c289-823c-4fc4-91ec-105284d93a3f" />
</p>

### 1.4 Ba cấp độ bảo mật

Ba cấp độ là cộng dồn. Muốn đạt L2 phải hoàn thành L1 trước.

<p align="center">
  <img width="1200" height="630" alt="Ba cấp độ bảo mật" src="https://github.com/user-attachments/assets/18c0f49c-d4dc-4c41-b94b-d1f9d1563a6a" />
</p>

| Cấp độ | Phạm vi | Đối tượng áp dụng |
| :--- | :--- | :--- |
| **L1 — Bắt buộc** | Giai đoạn 0–4: nền tảng, SSH chỉ dùng khóa, tường lửa, chống dò mật khẩu, tự động vá bảo mật | Mọi máy chủ |
| **L2 — Tiêu chuẩn** | L1 và giai đoạn 5–6: mạng riêng cho truy cập từ xa, công cụ làm việc | Máy chủ dùng thường xuyên, cần truy cập ngoài văn phòng |
| **L3 — Sản xuất** | L2 và giai đoạn 7–9: công khai website, sao lưu, giám sát | Máy chủ phục vụ khách hàng thật |

### 1.5 Thông tin cần chuẩn bị

| Thông tin | Ví dụ | Ghi chú |
| :--- | :--- | :--- |
| Địa chỉ IP máy chủ | `203.0.113.10` | Lấy từ bảng điều khiển của nhà cung cấp |
| Quyền truy cập `root` ban đầu | Mật khẩu hoặc SSH Key | Nhà cung cấp cấp khi khởi tạo |
| Khóa SSH Ed25519 | `~/.ssh/id_ed25519.pub` | Nằm trên máy cá nhân; nếu chưa có, tạo bằng `ssh-keygen -t ed25519` |
| Tên tài khoản quản trị | `admin_ops` | Không dùng tên phổ biến như `root`, `ubuntu`, `debian`, `test` |
| Tên máy chủ | `vps-prod-01` | Ngắn, dễ phân biệt khi quản lý nhiều máy |
| Múi giờ | `Asia/Ho_Chi_Minh` | Bảo đảm thời gian trong nhật ký trùng khớp |

### 1.6 Trọng tâm của báo cáo

Phần 4 là phần chính của báo cáo, gồm mười giai đoạn và chiếm phần lớn giá trị thực tế.

Trong mười giai đoạn, hai giai đoạn quyết định là **giai đoạn 2 (SSH chỉ dùng khóa)** và **giai đoạn 3 (tường lửa)**. Làm đúng thì máy chủ an toàn; làm sai thứ tự thì mất quyền truy cập. Các giai đoạn còn lại được phân loại như sau: giai đoạn 1 và 4 bắt buộc nhưng ít rủi ro; giai đoạn 5 và 6 là tiện ích, có thể làm sau; giai đoạn 7–9 chỉ cần khi đưa website ra khách hàng thật. Phần 5–8 là công cụ hỗ trợ nghiệm thu, vận hành và tự động hóa.

---

## 2. Hiện trạng trước khi áp dụng

<p align="center">
  <img width="1400" alt="Kiến trúc tổng quan" src="diagrams/hien-trang-may-chu-moi.png" />
</p>


Một máy chủ mới có ba nhóm điểm yếu. Mỗi nhóm tương ứng với một phần của quy trình.

| Điểm yếu | Hệ quả thực tế | Phần xử lý |
| :--- | :--- | :--- |
| Đăng nhập bằng mật khẩu `root`, cổng 22 mở cho toàn Internet | Bị thử mật khẩu tự động trong vài phút; mật khẩu yếu là mất máy | Giai đoạn 2 |
| Không có tường lửa hoặc tường lửa mở cho mọi địa chỉ | Mọi dịch vụ chạy trên máy đều lộ ra mạng ngoài | Giai đoạn 3 |
| Không có cơ chế vá bảo mật và không có bản sao dữ liệu | Lỗ hổng đã có bản vá vẫn bị khai thác; hỏng ổ đĩa là mất dữ liệu khách hàng | Giai đoạn 1, 4, 8 |

---

## 3. Đánh giá cá nhân về quy trình tham chiếu

### 3.1 Nguồn tham chiếu

Quy trình được xây dựng từ hai nguồn: hướng dẫn bảo mật VPS của levelsio và video thực nghiệm của ByteGrad. Cả hai đều hướng đến máy chủ có IP công khai. Điều kiện của công ty khác ở hai điểm: máy chủ nằm trong mạng nội bộ và chạy trên LXC/ZFS. Vì vậy quy trình được điều chỉnh thay vì sao chép.

### 3.2 Đánh giá cá nhân về quy trình nguồn

| Khía cạnh | Đánh giá | Cơ sở |
| :--- | :--- | :--- |
| Tư duy về thứ tự | Rất tốt | Điểm giá trị nhất của video: đặt đúng thứ tự giữa cấu hình khóa và tắt mật khẩu, giữa mở cổng và bật tường lửa |
| Tính tối giản | Rất tốt | Chỉ dùng công cụ có sẵn trong hệ điều hành |
| Chi phí | Rất tốt | Toàn bộ phần mềm miễn phí |
| Tính đầy đủ | Yếu | Không đề cập sao lưu, giám sát và kịch bản phục hồi. Đây là khoảng trống lớn nhất: máy chủ được bảo vệ tốt nhưng mất dữ liệu vẫn là sự cố nghiêm trọng |
| Mức độ phù hợp | Yếu nếu áp dụng nguyên bản | Video giả định máy chủ có IP công khai và mở SSH cho toàn Internet; máy chủ của công ty là máy nội bộ, chạy trên LXC/ZFS |
| Bảo mật ứng dụng | Chưa đề cập | Video dừng ở tầng hệ điều hành, không nói về quản lý bí mật, phân quyền cơ sở dữ liệu hay sao lưu dữ liệu khách hàng |

Ba nội dung được giữ nguyên từ video: thứ tự bốn bước nền tảng; nguyên tắc không có lệnh kiểm tra thì chưa coi là hoàn thành; và cách tiếp cận chỉ mở đúng cổng cần thiết.

Nội dung bổ sung do video còn thiếu: giai đoạn 7–9 về công khai website, sao lưu và giám sát; kiến trúc hai lớp phòng vệ phù hợp với máy chủ nội bộ; quy trình ứng phó sự cố và phương án hoàn tác.

Nhìn tổng thể, quy trình của levelsio mạnh về tư duy và thiếu về vận hành. Nếu chỉ làm đúng như video, máy chủ khó bị tấn công nhưng không có khả năng chịu sự cố. Đó là lý do tài liệu này dài hơn video.

### 3.3 Đánh giá cá nhân sau khi áp dụng

Sau khi áp dụng thực tế, quy trình tỏ ra hữu ích và phù hợp với điều kiện của công ty. Mỗi giai đoạn đều cần thiết, nhưng giai đoạn 1 và giai đoạn 2 có vai trò quyết định vì xử lý đúng điểm yếu phổ biến nhất của một máy chủ mới:

- Kiểm soát toàn bộ đường đăng nhập, loại bỏ rủi ro từ tài khoản đặt tên dễ đoán và mật khẩu yếu.
- Giảm nguy cơ lộ dữ liệu qua các kênh truy cập không được kiểm soát.
- Hạn chế khả năng khai thác lỗ hổng của hệ điều hành và của các ứng dụng web như Joomla, WordPress — nhóm phần mềm thường xuyên có bản vá bảo mật.
- Tạo nền tảng để các giai đoạn sau, gồm sao lưu và giám sát, phát huy tác dụng.

Cần nhận thức rõ: các biện pháp trong tài liệu nâng cao mức độ an toàn nhưng không loại bỏ hoàn toàn rủi ro. Không có cấu hình nào chống được toàn bộ tấn công, nhất là khai thác lỗi mới hoặc tấn công có chủ đích. Vì vậy người vận hành giữ vai trò quyết định: nhận thức về an toàn thông tin, thói quen cập nhật, kỷ luật bảo quản khóa và mật khẩu, việc tuân thủ quy trình khi có sự cố. Một quy trình tốt chỉ có giá trị khi người thực hiện hiểu và duy trì nó.

---

## 4. Mười giai đoạn triển khai

<p align="center">
  <img width="1400" alt="Bản đồ 10 giai đoạn" src="diagrams/03-ban-do-10-phase.png" />
</p>

**Sơ đồ 4.0: Mười giai đoạn theo ba cấp độ bảo mật.**

### 4.1 Giai đoạn 0 — Chuẩn bị và kiểm tra an toàn

**Bắt buộc · Không thể bỏ qua**

**Mục đích:** bảo đảm có đường truy cập dự phòng và ghi nhận thông số máy chủ trước khi can thiệp hệ thống.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 0" src="diagrams/20-gd0-buoc.png" />
</p>

**Sơ đồ 4.1: Trình tự năm bước của giai đoạn 0.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **0.1** | Mở console của nhà cung cấp | Thao tác trên trình duyệt tại trang quản trị | Console hiển thị dấu nhắc đăng nhập |
| **0.2** | Tạo cặp khóa SSH Ed25519 | `ssh-keygen -t ed25519 -C "vps-admin"` | `ls ~/.ssh/id_ed25519.pub` thấy tệp khóa |
| **0.3** | Mở hai phiên SSH | `ssh root@<IP>` trên hai cửa sổ riêng | Cả hai phiên đăng nhập thành công |
| **0.4** | Ghi nhận hệ điều hành và phần cứng | `hostname; ip -4 addr show \| grep inet; cat /etc/os-release \| head -2; free -h; nproc; df -h /; systemd-detect-virt` | Hiển thị đúng IP, phiên bản hệ điều hành, thông số phần cứng và kiểu ảo hóa |
| **0.5** | Ghi nhận mức sử dụng ổ đĩa ban đầu | `df -h /` | Ghi lại tỷ lệ sử dụng làm mốc so sánh |

<p align="center">
  <img width="1466" height="920" alt="Minh họa kiểm tra thông số" src="https://github.com/user-attachments/assets/93e0f06b-e28e-4279-bd4d-128799abc059" />
</p>

Nếu chưa mở được console dự phòng, dừng lại. Nếu `systemd-detect-virt` trả về `lxc`, ghi nhận vào hồ sơ vì bước 1.5 và 3.6 sẽ có hành vi khác.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** mở console dự phòng và duy trì hai phiên SSH trước khi thay đổi bất cứ thứ gì. Cách làm này phù hợp với mọi môi trường và đã thực hiện đúng.
- **Điều chỉnh tại công ty:** video giả định máy chủ có IP công khai nên đường dự phòng là web console của nhà cung cấp; máy chủ của công ty là LXC nội bộ nên đường dự phòng là console noVNC trên Proxmox, phải xác nhận với quản trị viên hạ tầng trước khi bắt đầu. Bước 0.4 được bổ sung kiểm tra kiểu ảo hóa vì kết quả này quyết định hành vi của giai đoạn 1 và giai đoạn 3.

---

### 4.2 Giai đoạn 1 — Thiết lập hệ thống nền tảng

**Bắt buộc**

**Mục đích:** cập nhật bản vá, cài đặt công cụ nền tảng và thiết lập cơ chế kiểm soát tài nguyên.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 1" src="diagrams/21-gd1-buoc.png" />
</p>

**Sơ đồ 4.2: Trình tự chín bước của giai đoạn 1.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **1.1** | Cập nhật và nâng cấp toàn bộ gói | `sudo apt update && sudo apt full-upgrade -y` | Không còn gói chờ nâng cấp |
| **1.2** | Cài bộ công cụ bảo mật và quản trị | `sudo apt install -y ufw fail2ban unattended-upgrades curl ca-certificates vim sudo logrotate` | `dpkg -l ufw fail2ban` hiển thị trạng thái `ii` |
| **1.3** | Đặt tên máy chủ | `sudo hostnamectl set-hostname <HOSTNAME>` | `hostname` trả về đúng tên mới |
| **1.4** | Đặt múi giờ | `sudo timedatectl set-timezone Asia/Ho_Chi_Minh` | `timedatectl` hiển thị đúng múi giờ |
| **1.5** | Kiểm tra RAM và swap. Trên LXC/ZFS không tạo được swap file | `free -h` | Ghi nhận dung lượng RAM thực tế; không có swap là bình thường |
| **1.6** | Giới hạn `/tmp` bằng tmpfs 1 GB | `echo 'tmpfs /tmp tmpfs defaults,nosuid,nodev,size=1G 0 0' \| sudo tee -a /etc/fstab && sudo mount /tmp` | `df -h /tmp` hiển thị tmpfs 1 GB |
| **1.7** | Giữ chính sách dọn bộ nhớ đệm mặc định | Kiểm tra `/etc/tmpfiles.d/` (chạy hằng ngày, giữ 30 ngày) | `systemd-tmpfiles --clean --dry-run` không có mục vượt ngưỡng |
| **1.8** | Giới hạn nhật ký systemd 500 MB | `sudo tee /etc/systemd/journald.conf.d/limit.conf` với `[Journal]`, `SystemMaxUse=500M`, `SystemMaxFileSize=50M`, rồi `sudo systemctl restart systemd-journald` | `journalctl --disk-usage` dưới 500 MB |
| **1.9** | Khởi động lại nếu có cập nhật nhân | `if [ -f /var/run/reboot-required ]; then sudo reboot; fi` | Máy chủ khởi động lại, SSH hoạt động trở lại |

<p align="center">
  <img width="640" height="270" alt="Kết quả cập nhật gói" src="https://github.com/user-attachments/assets/43d1503e-ba4a-471c-9f1e-5c38df4b70d7" />
  <img width="1248" height="250" alt="Kiểm tra gói đã cài" src="https://github.com/user-attachments/assets/efcf1a9a-01ce-4819-97f8-980bf5a108be" />
</p>
<p align="center">
  <img width="898" height="281" alt="Kiểm tra múi giờ" src="https://github.com/user-attachments/assets/55c9afa2-01fb-4143-bdf4-5a6d303250bd" />
  <img width="1019" height="384" alt="Kiểm tra dung lượng nhật ký" src="https://github.com/user-attachments/assets/c19a9a5b-278b-4ad3-a7e5-d299829342e2" />
</p>
<p align="center">
  <img width="1140" height="249" alt="Kiểm tra trạng thái khởi động lại" src="https://github.com/user-attachments/assets/4bd34186-01ea-4f9b-b26d-de24afb8908d" />
</p>

Trên LXC, các bước 1.6–1.8 vẫn chạy bình thường vì systemd và journald hoạt động độc lập trong container. Các dòng cảnh báo `Read-only file system` khi chạy `sysctl --system` là bình thường do vùng `/proc/sys` bị khóa ghi từ máy host.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** cập nhật toàn bộ gói, cài bộ công cụ cơ bản, đặt hostname và múi giờ. Đây là phần chuẩn và không cần thay đổi.
- **Điều chỉnh tại công ty:** bước tạo swap bị bỏ vì container trên ZFS từ chối swap file với lỗi `it appears to have holes`; thay bằng ghi nhận dung lượng RAM. Bước giới hạn `/tmp` phải đặt qua `/etc/fstab` trong container vì cấu hình từ phía host không còn sau khi khởi động lại. Bước giới hạn nhật ký cần tạo thư mục `journald.conf.d` trước khi ghi tệp, nếu không sẽ lỗi.

---

### 4.3 Giai đoạn 2 — Quản lý tài khoản và siết chặt SSH

**Bắt buộc · Rủi ro cao nhất**

**Mục đích:** vô hiệu hóa đăng nhập trực tiếp bằng `root` và tắt xác thực bằng mật khẩu. Sau giai đoạn này, đường truy cập duy nhất là SSH Key qua tài khoản quản trị.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 2" src="diagrams/22-gd2-buoc.png" />
</p>

**Sơ đồ 4.3: Trình tự chín bước của giai đoạn 2, có hai chốt kiểm tra.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **2.1** | Tạo tài khoản quản trị và cấp quyền `sudo` | Ubuntu: `sudo adduser <USER> && sudo usermod -aG sudo <USER>`<br>Debian: `sudo useradd -m -s /bin/bash <USER> && sudo usermod -aG sudo <USER>` | `id <USER>` cho thấy tài khoản thuộc nhóm `sudo` |
| **2.2** | Đặt mật khẩu mạnh cho tài khoản | `sudo passwd <USER>` | `sudo -l -U <USER>` xác nhận có quyền quản trị |
| **2.3** | Chép khóa công khai vào tài khoản | Từ máy cá nhân: `ssh-copy-id <USER>@<IP>`, hoặc dán khóa vào `authorized_keys` rồi đặt quyền `700` cho thư mục và `600` cho tệp | Cửa sổ terminal mới đăng nhập được bằng khóa, không hỏi mật khẩu |
| **2.4** | **Chốt 1:** xác nhận quyền quản trị trên phiên mới | `sudo -v && sudo whoami` | Hệ thống yêu cầu mật khẩu và trả về `root` |
| **2.5** | Ghi cấu hình siết chặt SSH | `sudo tee /etc/ssh/sshd_config.d/00-hardening.conf <<'EOF'` với `PermitRootLogin no`, `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `X11Forwarding no`, `AllowUsers <USER>`, kết thúc bằng `EOF` | `cat` tệp thấy đúng năm dòng, mỗi quy tắc một dòng |
| **2.6** | Kiểm tra cú pháp cấu hình | `sudo sshd -t` | Không có thông báo lỗi |
| **2.7** | Khởi động lại dịch vụ SSH | Ubuntu 24.04: `sudo systemctl restart ssh`<br>Ubuntu 22.04 và Debian 12: `sudo systemctl restart sshd` | `systemctl is-active ssh` hoặc `sshd` trả về `active` |
| **2.8** | **Chốt 2:** xác nhận `root` bị chặn | Mở terminal mới, thử `ssh <USER>@<IP>` và `ssh root@<IP>` | Quản trị vào được; `root` bị từ chối với `Permission denied` |
| **2.9** | Khóa mật khẩu `root` | `sudo passwd -l root` | `sudo passwd -S root` hiển thị `L` (Locked) |

<p align="center">
  <img width="1902" height="1019" alt="Minh họa kiểm tra cấu hình SSH" src="https://github.com/user-attachments/assets/659eab43-3b84-442d-9074-6d456a2f784a" />
</p>

Ubuntu 24.04 dùng socket activation với tên dịch vụ `ssh`; các bản cài đặt đám mây thường có `50-cloud-init.conf` bật xác thực mật khẩu, nên tệp `00-hardening.conf` phải được đọc trước. Ubuntu 22.04 và Debian 12 dùng tên `sshd`.

Khi mất kết nối SSH: vào console, sửa `/etc/ssh/sshd_config.d/00-hardening.conf` hoặc kiểm tra quyền thư mục `.ssh`, sau đó khởi động lại dịch vụ.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** thứ tự "cấu hình khóa trước, tắt mật khẩu sau" và nguyên tắc kiểm chứng bằng một phiên hoàn toàn mới. Đây là phần giá trị nhất của video và giữ nguyên.
- **Điều chỉnh tại công ty:** khi thao tác, năm dòng cấu hình bị dán thành một dòng nên `sshd -t` báo lỗi; cách làm đúng là ghi bằng heredoc `tee ... <<'EOF'`. Bổ sung bước khóa mật khẩu `root` bằng `passwd -l` vì video chỉ dừng ở `PermitRootLogin no`, và luôn chạy `sshd -t` trước khi khởi động lại dịch vụ.

---

### 4.4 Giai đoạn 3 — Tường lửa cấp máy chủ

**Bắt buộc · Rủi ro cao**

**Mục đích:** thiết lập lớp phòng vệ thứ hai trên máy chủ. Lớp thứ nhất là hạ tầng mạng của công ty, đã chặn truy cập từ ngoài. Lớp UFW bảo đảm chính sách chặn vẫn đúng khi lớp mạng thay đổi hoặc có sơ hở.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 3" src="diagrams/23-gd3-buoc.png" />
</p>

**Sơ đồ 4.4: Trình tự năm bước của giai đoạn 3.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **3.1** | Từ chối toàn bộ kết nối chiều đến | `sudo ufw default deny incoming` | Thông báo cập nhật chính sách |
| **3.2** | Cho phép kết nối chiều đi | `sudo ufw default allow outgoing` | Thông báo cập nhật chính sách |
| **3.3** | Cho phép dải mạng nội bộ công ty | `sudo ufw allow from 192.168.1.0/24`. Xác nhận dải mạng với bộ phận hạ tầng; nhiều phân đoạn thì chạy nhiều lệnh. Không dùng `anywhere` | Quy tắc được ghi nhận |
| **3.4** | Cho phép giao diện Tailscale (khi làm giai đoạn 5) | `sudo ufw allow in on tailscale0` | Quy tắc được ghi nhận; bỏ qua nếu Tailscale chạy chế độ userspace |
| **3.5** | Không mở cổng web inbound | Không có lệnh | `ufw status` không có quy tắc 80/443 |
| **3.6** | Kích hoạt tường lửa | `sudo ufw --force enable` | `Firewall is active and enabled on system startup` |
| **3.7** | Kiểm tra trạng thái và đăng nhập lại | `sudo ufw status verbose` | `Status: active` với đúng các quy tắc nội bộ |

<p align="center">
  <img width="1200" height="630" alt="Quy trình bảo mật mạng UFW" src="https://github.com/user-attachments/assets/1ada53ea-e416-47c0-a930-be6c911ef9c6" /><br />
  <em>Quy trình bảo mật mạng với UFW</em>
</p>
<p align="center">
  <img width="983" height="739" alt="Minh họa cấu hình UFW" src="https://github.com/user-attachments/assets/951fa2b7-fbaf-4fd2-a8d5-fdeb3e08c4b4" />
</p>

Không tắt hoặc nới lỏng UFW với lý do lớp mạng đã chặn. Thiết bị trong mạng công ty bị xâm nhập vẫn tiếp cận được máy chủ, nên các lớp bảo vệ SSH và chống dò mật khẩu vẫn bắt buộc. Biến thể chặt hơn: `sudo ufw allow from 192.168.1.0/24 to any port 22,3000,8080 proto tcp`. Nếu `ufw --force enable` báo lỗi nftables hoặc iptables, dừng lại và đề nghị quản trị viên Proxmox cấp quyền netfilter.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** chính sách `default deny incoming` và `default allow outgoing`. Đây là nền tảng đúng và giữ nguyên.
- **Điều chỉnh tại công ty:** video dùng `ufw allow OpenSSH` để mở cổng 22 cho mọi địa chỉ, phù hợp với máy chủ có IP công khai. Máy chủ của công ty nằm trong mạng nội bộ nên thay bằng `ufw allow from 192.168.1.0/24`, không mở cho toàn Internet. Bước mở cổng 80/443 cũng bỏ vì website đi qua Cloudflare Tunnel, không cần nhận kết nối trực tiếp.

---

### 4.5 Giai đoạn 4 — Cơ chế phòng vệ và cập nhật tự động

**Bắt buộc**

**Mục đích:** tự động chặn địa chỉ dò mật khẩu và tự động cài bản vá bảo mật.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 4" src="diagrams/24-gd4-buoc.png" />
</p>

**Sơ đồ 4.5: Hai nhánh song song của giai đoạn 4.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **4A.1** | Tạo cấu hình Fail2ban, đồng bộ lệnh chặn vào UFW | `sudo tee /etc/fail2ban/jail.local <<'EOF'` với `[DEFAULT]`, `banaction = ufw`, `[sshd]`, `enabled = true`, `maxretry = 5`, kết thúc bằng `EOF` | Tệp tồn tại và đúng nội dung |
| **4A.2** | Bật dịch vụ và cho tự khởi động | `sudo systemctl enable --now fail2ban` | `systemctl is-active fail2ban` trả về `active` |
| **4A.3** | Kiểm tra giám sát SSH | `sudo fail2ban-client status sshd` | Bảng trạng thái jail `sshd` |
| **4B.1** | Bật cập nhật tự động không tương tác | `echo 'unattended-upgrades unattended-upgrades/enable_auto_updates boolean true' \| sudo debconf-set-selections && sudo dpkg-reconfigure -f noninteractive unattended-upgrades` | `20auto-upgrades` có các giá trị `"1"` |
| **4B.2** | Kiểm tra nguồn cập nhật | `grep -A5 'Allowed-Origins' /etc/apt/apt.conf.d/50unattended-upgrades` | Có dòng chứa `security` |

<p align="center">
  <img width="1012" height="578" alt="Cấu hình Fail2ban" src="https://github.com/user-attachments/assets/3338fefa-80c7-49dd-9bf4-bdda1be6f646" />
  <img width="1460" height="489" alt="Trạng thái jail sshd" src="https://github.com/user-attachments/assets/2b3c4034-2145-4bbf-8363-2726a01b8249" />
</p>

Khai báo `banaction = ufw` giúp lệnh chặn của Fail2ban đồng bộ với UFW trên cả Ubuntu 24.04 và Debian 12.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** cài Fail2ban cho SSH và bật Unattended-Upgrades. Cấu hình giữ như video, không cần sửa.
- **Điều chỉnh tại công ty:** sau giai đoạn 2, máy chủ không còn nhận đăng nhập bằng mật khẩu nên Fail2ban chỉ còn tác dụng giảm nhiễu nhật ký và giảm tải do quét tự động; vì vậy giữ nhưng đặt ưu tiên thấp hơn phần cập nhật tự động. Trong hai phần, phần 4B được đánh giá quan trọng hơn vì phần lớn lỗ hổng bị khai thác là lỗ hổng đã có bản vá.

---

### 4.6 Giai đoạn 5 — Mạng riêng cho truy cập từ xa

**Cấp độ L2**

**Mục đích:** kết nối máy chủ vào mạng riêng ảo mã hóa để quản trị viên truy cập từ bất kỳ vị trí nào mà không mở cổng quản trị ra Internet.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 5" src="diagrams/25-gd5-buoc.png" />
</p>

**Sơ đồ 4.6: Trình tự của giai đoạn 5, có nhánh xử lý khi thiếu thiết bị TUN.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **5.1** | Cài đặt Tailscale | `curl -fsSL https://tailscale.com/install.sh \| sh` | `tailscale version` hiển thị phiên bản |
| **5.2** | Kết nối vào mạng riêng, bật SSH | Thủ công: `sudo tailscale up --ssh` rồi mở đường dẫn xác thực<br>Tự động: `sudo tailscale up --ssh --authkey=<TS_AUTHKEY>` | `tailscale status` hiển thị trực tuyến |
| **5.3** | Kiểm tra từ máy cá nhân | `tailscale ping <IP-Tailscale>` và `ssh <USER>@<IP-Tailscale>` | Ping thành công, SSH vào được |

<p align="center">
  <img width="1477" height="711" alt="Cài đặt Tailscale" src="https://github.com/user-attachments/assets/deed80a3-18e8-4c1e-afa9-a64534298c57" /><br />
  <em>Các câu lệnh cài đặt Tailscale</em>
</p>
<p align="center">
  <img width="954" height="463" alt="Truy cập qua Tailscale" src="https://github.com/user-attachments/assets/2bc40f71-abac-4deb-acc3-63bf989ccd88" /><br />
  <em>Truy cập máy chủ qua Tailscale trên PowerShell</em>
</p>

Khi container không có thiết bị TUN, `tailscaled` khởi động rồi tự dừng với thông báo `CreateTUN("tailscale0") failed; /dev/net/tun does not exist`. Kiểm tra bằng `ls -l /dev/net/tun`. Có hai cách xử lý: đề nghị quản trị viên Proxmox thêm hai dòng `lxc.cgroup2.devices.allow: c 10:200 rwm` và `lxc.mount.entry: /dev/net/tun dev/net/tun none bind,optional,create=file` rồi khởi động lại container; hoặc chạy chế độ userspace networking bằng cách ghi `FLAGS="--tun=userspace-networking --socks5-server=localhost:1055 --outbound-http-proxy-listen=localhost:1055"` vào `/etc/default/tailscaled`, sau đó `sudo systemctl reset-failed tailscaled && sudo systemctl restart tailscaled`.

Chế độ userspace không tạo giao diện `tailscale0`, do đó bỏ qua bước 3.4; máy chủ không làm exit node; ứng dụng trên máy chủ muốn ra mạng Tailscale phải đi qua proxy SOCKS5 tại `localhost:1055`.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** dùng Tailscale kết hợp `--ssh` để truy cập từ xa mà không mở cổng quản trị ra Internet. Hướng tiếp cận này phù hợp và giữ nguyên.
- **Điều chỉnh tại công ty:** container không có thiết bị `/dev/net/tun` nên dịch vụ khởi động rồi tự dừng. Phải chuyển sang chế độ userspace networking, đánh đổi ba điểm: không có giao diện `tailscale0` nên bỏ bước UFW 3.4, không dùng làm exit node, và ứng dụng trên máy chủ muốn ra mạng Tailscale phải qua proxy SOCKS5 tại `localhost:1055`. Với mục đích quản trị, các đánh đổi này chấp nhận được.

---

### 4.7 Giai đoạn 6 — Công cụ làm việc và phát triển

**Cấp độ L2**

**Mục đích:** thiết lập môi trường làm việc bền bỉ trên máy chủ và công cụ hỗ trợ lập trình trên dòng lệnh.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 6" src="diagrams/26-gd6-buoc.png" />
</p>

**Sơ đồ 4.7: Trình tự của giai đoạn 6, phần công cụ AI là tùy chọn.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **6.1** | Cài đặt tmux | `sudo apt install -y tmux` | `tmux -V` hiển thị phiên bản |
| **6.2** | Bật chuột và mở rộng lịch sử cuộn | Ghi vào `~/.tmux.conf`: `set -g mouse on` và `set -g history-limit 50000` | `tmux new -s main` mở phiên thành công |
| **6.3** | Cài Git để lưu lịch sử phiên bản | `sudo apt install -y git` | `git --version` hiển thị phiên bản |
| **6.4** | Cài công cụ lập trình AI *(tùy chọn — hiện chưa sử dụng trên máy chủ)* | `curl -fsSL https://claude.ai/install.sh \| bash` | `claude --version` trả về phiên bản |
| **6.5** | Đăng nhập tài khoản cho công cụ *(chỉ khi làm bước 6.4)* | Chạy `claude` và làm theo hướng dẫn | Chạy lại `claude` vào thẳng giao diện |

Ba công cụ chiếm dưới 500 MB dung lượng đĩa. Khi có Git host, mỗi thay đổi lớn nên được ghi nhận bằng một lần commit để có thể quay lại phiên bản trước.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** dùng tmux để giữ phiên làm việc khi mất kết nối và dùng Git host để lưu lịch sử phiên bản. Hai công cụ này phù hợp với cách làm việc thực tế và giữ nguyên.
- **Điều chỉnh tại công ty:** công cụ lập trình AI trong video chưa được sử dụng nên bước 6.4 và 6.5 để ở mức tùy chọn; thay vào đó bổ sung Git để đáp ứng đúng nhu cầu lưu phiên bản. Khi xử lý sự cố, tmux tỏ ra hữu ích hơn dự kiến vì các tiến trình dài như nâng cấp hay build không bị ngắt giữa chừng.

---

### 4.8 Giai đoạn 7 — Công khai dịch vụ web

**Cấp độ L3**

**Mục đích:** đưa website hoặc API ra Internet mà không mở cổng inbound. Lưu lượng đi qua Cloudflare; ứng dụng trên máy chủ chỉ chạy tại `127.0.0.1`.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 7" src="diagrams/27-gd7-buoc.png" />
</p>

**Sơ đồ 4.8: Trình tự năm bước của giai đoạn 7.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **7.1** | Cài đặt `cloudflared` | Thêm khóa GPG và kho `https://pkg.cloudflare.com/cloudflared any main`, rồi `sudo apt update && sudo apt install -y cloudflared` | `cloudflared --version` hiển thị phiên bản |
| **7.2** | Tạo tunnel gắn tài khoản Cloudflare | Tạo trên Cloudflare Zero Trust để lấy `CF_TUNNEL_TOKEN`, hoặc `cloudflared tunnel login` và `cloudflared tunnel create` | Tunnel xuất hiện trong danh sách quản lý |
| **7.3** | Trỏ tên miền về cổng nội bộ | Cấu hình `http://127.0.0.1:<PORT>` trên bảng điều khiển hoặc trong `/etc/cloudflared/config.yml` kèm `cloudflared tunnel route dns` | Bản ghi DNS được tạo |
| **7.4** | Cài làm dịch vụ hệ thống | `sudo cloudflared service install <CF_TUNNEL_TOKEN>` hoặc `sudo cloudflared service install && sudo systemctl enable --now cloudflared` | `systemctl is-active cloudflared` trả về `active`; Cloudflare báo `HEALTHY` |
| **7.5** | Kiểm tra từ bên ngoài | Mở `https://<HOSTNAME>` trên trình duyệt | Website phản hồi đúng, chứng chỉ HTTPS do Cloudflare cấp |

<p align="center">
  <img width="1280" height="647" alt="Cấu hình Cloudflare Tunnel" src="https://github.com/user-attachments/assets/8fafc8a4-8778-477f-8917-90942b1774a4" />
</p>

Khi chạy nhiều website khách hàng trên cùng một máy chủ, mỗi website là một mục ingress riêng, ví dụ `ten-mien-khach-a.com` về `http://127.0.0.1:3000` và `ten-mien-khach-b.com` về `http://127.0.0.1:8080`. Cần duy trì bảng đối chiếu tên miền, cổng nội bộ, thư mục mã nguồn và cơ sở dữ liệu của từng dự án.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** dùng Cloudflare Tunnel để đưa website ra Internet bằng kết nối chiều đi, không mở cổng inbound. Đây là điểm mạnh nhất của quy trình nguồn và giữ nguyên.
- **Điều chỉnh tại công ty:** công ty đã có gateway IP tĩnh đặt sau Cloudflare nên thực tế triển khai đi qua gateway; tunnel giữ lại làm phương án cho dự án mới. Trong quá trình chạy, domain bị vòng lặp chuyển hướng do Cloudflare để chế độ SSL linh hoạt; phải chuyển sang chế độ đầy đủ thì mới hoạt động, đây là bước kiểm tra cần bổ sung so với video.

---

### 4.9 Giai đoạn 8 — Sao lưu và phục hồi dữ liệu

**Cấp độ L3 · Chưa hoàn thành do chờ hạ tầng**

**Mục đích:** bảo đảm dữ liệu quan trọng có bản sao mã hóa nằm ngoài máy chủ và đã được kiểm chứng khả năng khôi phục.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 8" src="diagrams/28-gd8-buoc.png" />
</p>

**Sơ đồ 4.9: Trình tự năm bước của giai đoạn 8, có vòng kiểm tra khôi phục.**

Phạm vi sao lưu không gồm toàn bộ hệ thống. Phạm vi gồm mã nguồn và dữ liệu của từng dự án, cơ sở dữ liệu từng website, tệp cấu hình ứng dụng và danh sách gói phần mềm đã cài.

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **8.1** | Cài đặt restic | `sudo apt install -y restic` | `restic version` hiển thị phiên bản |
| **8.2** | Cấu hình kho và khởi tạo repository | Tạo `/etc/restic.env` (quyền `600`, chủ `root`) chứa `RESTIC_REPOSITORY`, `RESTIC_PASSWORD`; chạy `source /etc/restic.env && restic init` | `restic snapshots` kết nối thành công |
| **8.3** | Lịch sao lưu hằng ngày, giữ 30 ngày | Tạo `/usr/local/bin/backup.sh`, `restic-backup.service` và `restic-backup.timer` | `systemctl list-timers \| grep restic` hiển thị lịch chạy |
| **8.4** | Ghi danh sách gói phần mềm | `dpkg --get-selections > /etc/backup-package-list.txt` | Tệp được tạo và nằm trong phạm vi sao lưu |
| **8.5** | Khôi phục thử | `source /etc/restic.env && restic restore latest --target /tmp/restore-test` | Dữ liệu khôi phục đầy đủ; sau đó xóa thư mục tạm |

Không đưa mật khẩu hoặc khóa truy cập vào câu lệnh và không lưu trong kho mã nguồn. Toàn bộ thông tin nhạy cảm đặt trong `/etc/restic.env` với quyền `600`.

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** nguyên tắc sao lưu ra ngoài máy chủ và bắt buộc khôi phục thử trước khi coi là hợp lệ. Nguyên tắc này đúng và được giữ nguyên.
- **Điều chỉnh tại công ty:** chưa có kho lưu trữ nên giai đoạn này chưa triển khai; phạm vi cũng thu hẹp còn mã nguồn và cơ sở dữ liệu khách hàng thay vì nhiều thư mục hệ thống. Khi có hạ tầng, chỉ cần đổi đường dẫn kho và chạy lại theo đúng trình tự đã thiết kế.

---

### 4.10 Giai đoạn 9 — Giám sát và kiểm toán

**Cấp độ L3**

**Mục đích:** theo dõi dấu hiệu đăng nhập bất thường, theo dõi tài nguyên và đánh giá định kỳ mức độ an toàn.

<p align="center">
  <img width="1400" alt="Các bước giai đoạn 9" src="diagrams/29-gd9-buoc.png" />
</p>

**Sơ đồ 4.10: Trình tự năm bước của giai đoạn 9.**

| Bước | Nội dung công việc | Lệnh thực thi | Cách kiểm tra và kết quả kỳ vọng |
| :--- | :--- | :--- | :--- |
| **9.1** | Kiểm tra nhật ký xác thực SSH 24 giờ | `sudo journalctl -u ssh -u sshd --since "24 hours ago" --no-pager \| tail -n 50` | Đọc và trích xuất được nhật ký |
| **9.2** | Cảnh báo khi ổ đĩa vượt 80% | Tạo `/usr/local/bin/disk-alert.sh`, `disk-alert.service`, `disk-alert.timer` chạy mỗi 6 giờ | `systemctl list-timers \| grep disk-alert` hiển thị lịch |
| **9.3** | Cài đặt Lynis | `sudo apt install -y lynis` | `lynis --version` hiển thị phiên bản |
| **9.4** | Chạy đánh giá bảo mật | `sudo lynis audit system --quick` | Báo cáo có chỉ số Hardening Index |
| **9.5** | Giám sát uptime từ bên ngoài | Đăng ký URL trên UptimeRobot, Better Stack hoặc Cloudflare Notification | Nhận cảnh báo khi dịch vụ ngừng phản hồi |

**Nhận định cá nhân:**

- **Giữ nguyên từ levelsio:** theo dõi nhật ký đăng nhập và chạy kiểm toán định kỳ. Cách tiếp cận giữ nguyên.
- **Điều chỉnh tại công ty:** thay vì làm đủ năm bước ngay, ưu tiên hai bước rẻ và hiệu quả nhất là giám sát uptime từ bên ngoài và cảnh báo dung lượng ổ đĩa; hai bước này xử lý phần lớn sự cố thực tế. Kiểm toán bằng Lynis chuyển sang tần suất hằng quý thay vì chạy thường xuyên.

---

## 5. Danh mục nghiệm thu

Chạy lần lượt các lệnh dưới đây sau khi hoàn thành các giai đoạn theo cấp độ mục tiêu. Hệ thống chỉ được đưa vào sử dụng khi toàn bộ kết quả khớp với cột kỳ vọng.

| Mã | Hạng mục kiểm tra | Lệnh kiểm tra | Kết quả đạt chuẩn |
| :--- | :--- | :--- | :--- |
| **A1** | Gói phần mềm đã cập nhật | `apt list --upgradable` | Danh sách trống |
| **A2** | Chặn đăng nhập bằng `root` | `sudo sshd -T \| grep -i permitrootlogin` | `permitrootlogin no` |
| **A3** | Tắt đăng nhập bằng mật khẩu | `sudo sshd -T \| grep -i ^passwordauthentication` | `passwordauthentication no` |
| **A4** | Giới hạn tài khoản SSH | `sudo sshd -T \| grep -i allowusers` | `allowusers <USER>` |
| **A5** | Tường lửa đúng quy tắc | `sudo ufw status` | `Status: active`, chỉ quy tắc dải mạng nội bộ |
| **A6** | Fail2ban bảo vệ SSH | `sudo fail2ban-client status sshd` | Bảng trạng thái jail `sshd` |
| **A7** | Tự động cập nhật đã bật | `cat /etc/apt/apt.conf.d/20auto-upgrades` | Có `APT::Periodic::Unattended-Upgrade "1";` |
| **A8** | Trạng thái swap theo môi trường | `swapon --show` | Trống là đúng với LXC/ZFS |
| **A9** | `/tmp` dùng tmpfs 1 GB | `df -h /tmp` | Hiển thị tmpfs 1 GB |
| **A10** | Nhật ký trong giới hạn | `journalctl --disk-usage` | Không vượt 500 MB |
| **A11** | Tailscale hoạt động *(L2+)* | `tailscale status` | Trực tuyến, đã bật SSH |
| **A12** | Cloudflare Tunnel hoạt động *(L3)* | `systemctl is-active cloudflared` | `active` |
| **A13** | Lịch sao lưu đã kích hoạt *(L3)* | `systemctl list-timers \| grep restic` | Có lịch chạy |
| **A14** | Khôi phục bản sao lưu *(L3)* | Theo bước 8.5 | Dữ liệu khôi phục đầy đủ |
| **A15** | Cổng đang lắng nghe | `sudo ss -tulpn` | Chỉ dịch vụ hợp lệ: `sshd`, `tailscaled`, ứng dụng tại `127.0.0.1` |
| **A16** | Giám sát ổ đĩa *(L3)* | `systemctl list-timers \| grep disk-alert` | Có lịch kiểm tra mỗi 6 giờ |

---

## 6. Vận hành và bảo trì

Bảo mật là việc duy trì, không phải việc làm một lần. Lịch dưới đây là mức tối thiểu để hệ thống không xuống cấp sau vài tháng.

<p align="center">
  <img width="1200" alt="Lịch vận hành" src="diagrams/08-lich-van-hanh.png" />
</p>

**Sơ đồ 6.1: Lịch vận hành hằng tuần, hằng tháng và hằng quý.**

### 6.1 Bảo trì hằng tuần

```bash
# Cập nhật gói phần mềm thông thường
sudo apt update && sudo apt full-upgrade -y

# Thống kê số lần dò mật khẩu thất bại trong 7 ngày
sudo journalctl -u ssh -u sshd --since "7 days ago" --no-pager | grep -i "failed" | wc -l

# Kiểm tra danh sách IP bị Fail2ban khóa
sudo fail2ban-client status sshd

# Kiểm tra dung lượng ổ đĩa và bộ nhớ tạm
df -h / /tmp
```

### 6.2 Bảo trì hằng tháng

<p align="center">
  <img width="1200" height="630" alt="Minh họa bảo trì hằng tháng" src="https://github.com/user-attachments/assets/ec184213-3076-40e7-90b3-6d293dba79ec" />
</p>

- Kiểm tra dung lượng RAM và các tiến trình tiêu tốn tài nguyên.
- Chạy `restic check` và khôi phục thử một bản sao lưu.
- Rà soát tài khoản có quyền `sudo` và danh sách khóa SSH được phép.
- Kiểm tra hạn chứng chỉ TLS.

### 6.3 Ứng phó khi nghi ngờ máy chủ bị xâm nhập

<p align="center">
  <img width="1200" height="630" alt="Quy trình ứng phó xâm nhập" src="https://github.com/user-attachments/assets/42340ba4-3fdd-4ca7-9624-08e13e8b3c89" />
</p>

1. Ngắt kết nối mạng nếu có dấu hiệu rõ ràng, giữ nguyên ổ đĩa để điều tra.
2. Ghi lại thời điểm phát hiện và các dấu hiệu ban đầu.
3. Kiểm tra nhật ký đăng nhập, danh sách tiến trình và cổng đang mở.
4. Thu hồi và cấp lại toàn bộ khóa: Tailscale, token Cloudflare Tunnel, mật khẩu kho sao lưu, các khóa API từng lưu trên máy chủ.
5. Khôi phục từ bản sao lưu đã kiểm chứng, vá lỗ hổng trước khi đưa trở lại hoạt động.

### 6.4 Ứng phó khi dung lượng ổ đĩa tăng bất thường

<p align="center">
  <img width="1200" height="630" alt="Quy trình ứng phó đầy ổ đĩa" src="https://github.com/user-attachments/assets/90d98a24-b65c-4d88-8acb-aba43da5441e" />
</p>

1. Xác định thư mục chiếm dụng: `sudo du -xh / --max-depth=2 | sort -h | tail -n 20`.
2. Kiểm tra dung lượng nhật ký: `journalctl --disk-usage`.
3. Dọn nhật ký: `sudo journalctl --vacuum-size=200M`.
4. Rà soát lại các giới hạn tại bước 1.6–1.8 và cảnh báo tại bước 9.2.

---

## 7. Xử lý sự cố thường gặp

<p align="center">
  <img width="620" alt="Cây quyết định khi mất SSH" src="diagrams/07-cay-quyet-dinh-mat-ssh.png" />
</p>

**Sơ đồ 7.1: Cây quyết định khi mất kết nối SSH.**

| Triệu chứng | Nguyên nhân | Cách khắc phục |
| :--- | :--- | :--- |
| Mất SSH ngay sau khi bật UFW | Chưa chạy bước 3.3 trước khi kích hoạt | Vào console, chạy `sudo ufw allow from 192.168.1.0/24 && sudo ufw reload` |
| `Permission denied (publickey)` | Khóa chép sai, sai tài khoản hoặc sai quyền `.ssh` | Kiểm tra `authorized_keys`, đặt `700` cho thư mục, `600` cho tệp, `chown -R <USER>:<USER>` |
| Đổi cổng SSH không có hiệu lực | Ubuntu 24.04 quản lý cổng qua `ssh.socket` | Sửa `ListenStream=` bằng `sudo systemctl edit ssh.socket`, rồi `daemon-reload` và restart |
| Không kết nối được dù cấu hình đúng | Địa chỉ bị Fail2ban khóa tạm thời | Đăng nhập từ mạng khác hoặc console, chạy `sudo fail2ban-client set sshd unbanip <IP>` |
| `sshd -t` báo lỗi cú pháp | Sai tên từ khóa hoặc thiếu tham số | Sửa tệp; không restart dịch vụ cho đến khi `sshd -t` sạch lỗi |
| Không kích hoạt được Tailscale trong script | Thiếu hoặc hết hạn `TS_AUTHKEY` | Tạo khóa mới trong Admin Console, chạy lại `sudo tailscale up --ssh --authkey=<KEY>` |
| `tailscaled` tự dừng, log ghi `/dev/net/tun does not exist` | Container chưa được cấp thiết bị TUN | Đề nghị cấp TUN hoặc chuyển sang chế độ userspace tại giai đoạn 5 |
| Tunnel kết nối nhưng web trả 502 hoặc 404 | Sai tên miền hoặc sai cổng nội bộ | Kiểm tra `curl -I http://127.0.0.1:<PORT>` và sửa cấu hình ingress |
| `swapon` báo "it appears to have holes" | Hệ thống tệp ZFS không hỗ trợ swap file | Giới hạn môi trường: xóa tệp swap, gỡ dòng trong `/etc/fstab`, bỏ qua bước này |
| Dung lượng tăng bất thường sau vài tuần | Nhật ký hoặc dữ liệu tạm không giới hạn | Làm theo mục 6.4, rà soát lại bước 1.6–1.8 và 9.2 |

---

## 8. Thiết kế script tự động hóa

Bảng dưới đây quy định cấu trúc tham số và biến đầu vào để chuyển quy trình thành một tệp script duy nhất (`vps-harden.sh`). Mã nguồn script và hướng dẫn sử dụng được phát hành trong hai tệp riêng kèm theo báo cáo.

| Giai đoạn | Tham số | Tự động hóa hoàn toàn | Biến đầu vào |
| :--- | :--- | :---: | :--- |
| Giai đoạn 0 | `--precheck` | Có (chỉ kiểm tra và in hướng dẫn) | Không |
| Giai đoạn 1 | `--base` | Có | `HOSTNAME`, `TZ`, `TMP_SIZE` (mặc định `1G`) |
| Giai đoạn 2 | `--ssh` | Có, trừ bước đặt mật khẩu `sudo` | `ADMIN_USER`, `PUB_KEY` |
| Giai đoạn 3 | `--firewall` | Có | `LAN_SUBNET` (mặc định `192.168.1.0/24`), `DEV_PORTS`, `WITH_TAILSCALE` |
| Giai đoạn 4 | `--protection` | Có | `F2B_MAXRETRY` |
| Giai đoạn 5 | `--tailscale` | Có nếu cung cấp `TS_AUTHKEY` | `TS_AUTHKEY` |
| Giai đoạn 6 | `--devtools` | Có, trừ bước đăng nhập | Không |
| Giai đoạn 7 | `--tunnel` | Có nếu cung cấp `CF_TUNNEL_TOKEN` | `CF_TUNNEL_TOKEN`, `CF_TUNNEL_NAME`, `CF_HOSTNAME`, `ORIGIN_PORT` |
| Giai đoạn 8 | `--backup` | Có | `BACKUP_REPO`, `RESTIC_PASSWORD`, `BACKUP_PATHS` |
| Giai đoạn 9 | `--audit` | Có | `DISK_ALERT_THRESHOLD` (mặc định `80`) |
| Nghiệm thu | `--verify` | Có | Chạy toàn bộ mục 5 |
| Tổng thể | `--all --level <L1\|L2\|L3>` | Có | Thực thi tuần tự theo cấp độ đã chọn |

---

*Tài liệu do nhóm hạ tầng biên soạn trên cơ sở định hướng của anh Tony và nội dung video tham chiếu. Góp ý xin gửi về người thực hiện để cập nhật phiên bản tiếp theo.*
