---
name: check-cluster
description: Kiểm tra toàn diện sức khỏe cụm PostgreSQL 16 (tài nguyên, dịch vụ, replication, WAL, log) trên pg-primary, pg-standby và pg-backup khi người dùng yêu cầu kiểm tra trạng thái cụm.
---

# Workflow: Kiểm tra sức khỏe cụm PostgreSQL (`check-cluster`)

## Quy tắc bắt buộc
- Tuân thủ [GEMINI.md](../../../GEMINI.md): mọi lệnh từ xa phải dùng cú pháp `ssh -o BatchMode=yes -o ConnectTimeout=5 <tên-máy> "<câu-lệnh>"`.
- **Trước khi người dùng bấm duyệt chạy mỗi lệnh**, phải giải thích cặn kẽ từng câu lệnh, ý nghĩa từng tham số/cờ (`-`, `--`) và tác động dự kiến bằng tiếng Việt.
- Tất cả các bước trong skill này đều là **chỉ đọc (read-only)**, không thay đổi cấu hình hay dữ liệu.

## Các bước thực hiện

### 1. Kiểm tra tài nguyên hệ thống trên cả 3 máy (`pg-primary`, `pg-standby`, `pg-backup`)
Chạy kiểm tra song song trên cả 3 máy ảo:
- Dung lượng ổ đĩa (`df -h`), đặc biệt theo dõi phân vùng gốc `/` và phân vùng dữ liệu `/mnt/data80g`.
- Bộ nhớ RAM và Swap (`free -h`) — lưu ý `pg-standby` có cấu hình RAM thấp hơn (`1.9Gi`) so với `pg-primary` và `pg-backup` (`7.8Gi`).
- Thời gian hoạt động và tải hệ thống (`uptime`).

### 2. Kiểm tra dịch vụ PostgreSQL và tiến trình liên quan
- Trên `pg-primary` và `pg-standby`:
  - Kiểm tra trạng thái dịch vụ systemd `postgresql@16-main.service` (`systemctl status postgresql@16-main --no-pager`).
  - Liệt kê cổng đang lắng nghe của PostgreSQL (`ss -tlnp | grep 5432`).
- Trên `pg-backup`:
  - Kiểm tra các dịch vụ/tiến trình liên quan đến backup đang chạy hoặc lịch trình tự động (`systemctl list-timers --all --no-pager`).

### 3. Kiểm tra trạng thái Replication và WAL
- Trên `pg-primary` (chạy bằng user `postgres` qua `sudo -u postgres psql ...`):
  - Xác nhận vai trò primary: `SELECT pg_is_in_recovery();` (kỳ vọng `f` / `false`).
  - Kiểm tra kết nối tới standby: `SELECT client_addr, usename, application_name, state, sync_state, sent_lsn, write_lsn, flush_lsn, replay_lsn FROM pg_stat_replication;`
  - Kiểm tra replication slots: `SELECT slot_name, slot_type, active, restart_lsn, confirmed_flush_lsn FROM pg_replication_slots;`
- Trên `pg-standby`:
  - Xác nhận vai trò standby: `SELECT pg_is_in_recovery();` (kỳ vọng `t` / `true`).
  - Kiểm tra luồng nhận WAL: `SELECT status, receive_start_lsn, received_lsn, latest_end_lsn, sender_host, sender_port FROM pg_stat_wal_receiver;`
  - Kiểm tra độ trễ replay: `SELECT pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn(), pg_last_xact_replay_timestamp();`

### 4. Kiểm tra thư mục dữ liệu, archiving và log gần nhất
- Trên `pg-primary` và `pg-standby`:
  - Kiểm tra `data_directory`, `archive_mode`, `archive_command` và thống kê `pg_stat_archiver`.
  - Xem 30 dòng log gần nhất trong `/var/log/postgresql/` hoặc `journalctl -u postgresql@16-main -n 30 --no-pager` để phát hiện lỗi/cảnh báo.
- Trên cả 3 máy:
  - Kiểm tra nội dung bước đầu tại `/mnt/data80g` (`ls -lh /mnt/data80g`).

### 5. Tổng hợp báo cáo
Trình bày bảng tổng hợp trạng thái từng máy (`pg-primary`, `pg-standby`, `pg-backup`) và nêu rõ các điểm bất thường cần xử lý nếu có:
- Phân vùng `/` hoặc `/mnt/data80g` sử dụng vượt ngưỡng `80%`.
- `pg-standby` thiếu RAM khả dụng hoặc mất đồng bộ replication / `pg_stat_replication` trống.
- Lỗi archive WAL (`failed_count > 0`) hoặc lỗi nghiêm trọng trong log PostgreSQL.
