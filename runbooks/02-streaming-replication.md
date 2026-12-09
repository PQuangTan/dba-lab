# Runbook 02: Cấu hình Streaming Replication (`pg-primary` -> `pg-standby`)

> Áp dụng cho cụm lab: `pg-primary` (Primary) và `pg-standby` (Standby), PostgreSQL 16 trên Ubuntu 24.04 LTS.
> Quy ước SSH từ Windows 10 theo [GEMINI.md](../GEMINI.md): luôn dùng `ssh -o BatchMode=yes -o ConnectTimeout=5 <tên-máy> "..."`.

## Mục tiêu
- Thiết lập cơ chế Streaming Replication liên tục từ `pg-primary` sang `pg-standby`.
- Tạo tài khoản chuyên dụng cho replication, replication slot để tránh mất WAL khi standby tạm ngắt kết nối, và quy tắc `pg_hba.conf` an toàn.
- Đảm bảo `pg-standby` chạy ở chế độ `hot_standby` (có thể đọc dữ liệu ở chế độ chỉ đọc).

## Các bước thực hiện

### Bước 1: Chuẩn bị trên `pg-primary`
- Kiểm tra phân giải tên/IP và thông cổng `5432` giữa `pg-primary` và `pg-standby`.
- Tạo role replication chuyên dụng trên `pg-primary` (ví dụ `CREATE ROLE replicator WITH REPLICATION LOGIN PASSWORD '...';`).
- Tạo physical replication slot (ví dụ `SELECT pg_create_physical_replication_slot('standby_slot');`).
- Cấu hình `/etc/postgresql/16/main/conf.d/replication.conf` (các tham số gợi ý: `listen_addresses`, `wal_level = replica`, `max_wal_senders`, `max_replication_slots`, `wal_keep_size`).
- Mở quyền kết nối `replication` từ IP của `pg-standby` trong `/etc/postgresql/16/main/pg_hba.conf`.
- Reload/restart `postgresql@16-main` trên `pg-primary` theo yêu cầu từng tham số.

### Bước 2: Khởi tạo dữ liệu nền trên `pg-standby`
- Dừng `postgresql@16-main` trên `pg-standby`.
- Sao lưu hoặc dọn sạch thư mục dữ liệu cũ trên `pg-standby` (đảm bảo giữ đúng phân tách `pg_wal` nếu đã tách đĩa ở Runbook 01).
- Chạy `pg_basebackup` dưới quyền user `postgres` từ `pg-standby` kéo dữ liệu từ `pg-primary` với các cờ `-R` (tự tạo `standby.signal` và `primary_conninfo`), `-S standby_slot`, `-X stream`, `-P`.
- Kiểm tra và bổ sung cấu hình cần thiết trên `pg-standby` (như `hot_standby = on`, `primary_slot_name`, cân chỉnh `shared_buffers` phù hợp RAM 1.9Gi của `pg-standby`).

### Bước 3: Khởi động `pg-standby` và kiểm tra đồng bộ thử
- Khởi động `postgresql@16-main` trên `pg-standby`.
- Tạo một bảng hoặc bản ghi thử trên `pg-primary` và kiểm tra dữ liệu xuất hiện tức thời trên `pg-standby`.

## Lệnh kiểm tra kết quả
- Kiểm tra danh sách standby đang kết nối và lag trên `pg-primary`:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-primary "sudo -u postgres psql -c 'SELECT pid, usename, application_name, client_addr, state, sync_state, sent_lsn, write_lsn, flush_lsn, replay_lsn FROM pg_stat_replication;'"
  ```
- Kiểm tra trạng thái replication slot trên `pg-primary`:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-primary "sudo -u postgres psql -c 'SELECT slot_name, slot_type, active, restart_lsn FROM pg_replication_slots;'"
  ```
- Kiểm tra trạng thái recovery và nhận WAL trên `pg-standby`:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-standby "sudo -u postgres psql -c 'SELECT pg_is_in_recovery();' -c 'SELECT status, sender_host, received_lsn, latest_end_lsn FROM pg_stat_wal_receiver;'"
  ```
- Hoặc chạy script tổng hợp [healthcheck.sql](../scripts/healthcheck.sql) trên `pg-primary`.

## Các lỗi thường gặp
- **Không kết nối được cổng 5432 (`Connection refused` / timeout)**: Quên cấu hình `listen_addresses = '*'` (hoặc IP nội bộ) trong `postgresql.conf`, hoặc firewall (`ufw`/`iptables`) chặn cổng `5432`.
- **Lỗi xác thực `pg_hba.conf` (`no pg_hba.conf entry for replication connection`)**: Thiếu dòng `host replication <user> <IP-standby>/32 scram-sha-256` hoặc chưa chạy `pg_reload_conf()`.
- **Standby mất kết nối lâu làm đầy `pg_wal` trên Primary**: Do `replication slot` giữ lại các tệp WAL chưa gửi được; cần theo dõi `active` và dung lượng `pg_wal`, hoặc thiết lập `max_slot_wal_keep_size`.
- **Standby không khởi động do thiếu RAM**: Dùng nguyên cấu hình `shared_buffers` của `pg-primary` (`7.8Gi` RAM) copy sang `pg-standby` (`1.9Gi` RAM) khiến PostgreSQL vượt ngưỡng bộ nhớ hệ thống.
