# Runbook 04: Quy trình Failover & Switchover khi `pg-primary` gặp sự cố

> Áp dụng cho cụm lab: `pg-primary` (Primary ban đầu), `pg-standby` (Standby ban đầu) và `pg-backup`.
> Quy ước SSH từ Windows 10 theo [GEMINI.md](../GEMINI.md): luôn dùng `ssh -o BatchMode=yes -o ConnectTimeout=5 <tên-máy> "..."`.

## Mục tiêu
- Phân biệt rõ và thực hiện đúng quy trình **Switchover** (chuyển đổi vai trò có kế hoạch, không mất dữ liệu) và **Failover** (chuyển đổi khẩn cấp khi `pg-primary` sập đột ngột).
- Thăng cấp (promote) `pg-standby` lên làm Primary mới an toàn, tránh tình trạng Split-Brain (hai node cùng nhận ghi).
- Đồng bộ lại node Primary cũ thành Standby mới bằng `pg_rewind` (hoặc `pg_basebackup`) để khôi phục cấu trúc HA cho cụm.

## Các bước thực hiện

### Bước 1: Xác minh sự cố và ngăn Split-Brain
- Kiểm tra tình trạng `pg-primary` (SSH, `systemctl status postgresql@16-main`, log hệ thống) để phân biệt lỗi tạm thời với lỗi mất khả năng phục hồi nhanh.
- Nếu thực hiện **Failover khẩn cấp**: đảm bảo `pg-primary` cũ đã dừng hoàn toàn dịch vụ PostgreSQL (hoặc cô lập mạng) trước khi promote `pg-standby` để tuyệt đối không xảy ra Split-Brain.
- Nếu thực hiện **Switchover có kế hoạch**: kiểm tra `replay_lag` trên `pg-primary` đã về `0`, sau đó chạy `CHECKPOINT;` và dừng êm `postgresql@16-main` trên `pg-primary`.

### Bước 2: Thăng cấp (Promote) `pg-standby` thành Primary mới
- Kiểm tra lại vị trí WAL cuối cùng đã nhận và replay trên `pg-standby` (`pg_last_wal_receive_lsn()`, `pg_last_wal_replay_lsn()`).
- Thực hiện promote trên `pg-standby` bằng một trong các cách chuẩn của PostgreSQL 16:
  - `sudo -u postgres /usr/lib/postgresql/16/bin/pg_ctl -D /var/lib/postgresql/16/main promote`
  - Hoặc chạy SQL: `SELECT pg_promote();`
- Xác nhận `pg-standby` đã thoát khỏi recovery (`pg_is_in_recovery() = false`) và tăng `timeline` mới trong log.
- Kiểm tra cấu hình `archive_command` và `pg_hba.conf` trên Primary mới để sẵn sàng tiếp tục đẩy WAL về `pg-backup` và phục vụ kết nối ứng dụng.

### Bước 3: Đưa node Primary cũ (`pg-primary`) quay lại làm Standby mới
- Đảm bảo PostgreSQL trên node cũ đang dừng.
- Kiểm tra điều kiện dùng `pg_rewind` (`wal_log_hints = on` hoặc bật `data_checksums`):
  - Nếu đủ điều kiện: chạy `pg_rewind` trỏ về Primary mới để đồng bộ phần block khác biệt nhanh chóng.
  - Nếu không đủ điều kiện: dựng lại bằng `pg_basebackup` từ Primary mới.
- Tạo tệp `standby.signal` và cấu hình `primary_conninfo` / `primary_slot_name` trỏ về Primary mới (và điều chỉnh thông số RAM nếu vai trò giữa `pg-primary` 7.8Gi và `pg-standby` 1.9Gi đảo chiều lâu dài).
- Khởi động lại PostgreSQL trên node cũ ở vai trò Standby mới.

### Bước 4: Switchback (tùy chọn — trả vai trò chính về `pg-primary`)
- Thực hiện switchover có kế hoạch ngược lại sau khi xác nhận `pg-primary` đã đồng bộ ổn định với `lag = 0` và hệ thống phần cứng đã bình thường.

## Lệnh kiểm tra kết quả
- Xác nhận node vừa promote đã trở thành Primary (`f`) và cho phép ghi:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-standby "sudo -u postgres psql -c 'SELECT pg_is_in_recovery();' -c 'SELECT pid, client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;'"
  ```
- Xác nhận node cũ đã quay lại ở vai trò Standby (`t`) và nhận WAL bình thường:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-primary "sudo -u postgres psql -c 'SELECT pg_is_in_recovery();' -c 'SELECT status, sender_host, received_lsn, latest_end_lsn FROM pg_stat_wal_receiver;'"
  ```
- Kiểm tra timeline mới trong log trên Primary mới:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-standby "journalctl -u postgresql@16-main -n 30 --no-pager"
  ```

## Các lỗi thường gặp
- **Split-Brain (2 Primary cùng chạy)**: Promote `pg-standby` trong khi `pg-primary` cũ vẫn còn sống và nhận ghi từ ứng dụng, dẫn đến phân kỳ dữ liệu.
- **`pg_rewind` báo lỗi `requires wal_log_hints to be enabled or data checksums`**: Do chưa bật `wal_log_hints = on` (hoặc `initdb --data-checksums`) trước khi sự cố xảy ra; khi đó phải dùng `pg_basebackup` thay thế.
- **Node standby mới không theo kịp timeline mới của Primary**: Quên bật `recovery_target_timeline = 'latest'` (mặc định trên PG 12+ là `'latest'`, nhưng cần kiểm tra nếu cấu hình tùy chỉnh) hoặc thiếu tệp `.history` trong archive.
- **Quên chuyển hướng `archive_command` / `backup` sang Primary mới**: Sau khi failover, WAL mới sinh ra trên `pg-standby` (Primary mới) không được đẩy về `pg-backup` nếu chưa cấu hình sẵn trên cả hai node.
