# CHƯƠNG TRÌNH THỬ VIỆC DBA (4-8 Tuần)

## Tổng quan môi trường Lab yêu cầu

- **OS:** Ubuntu 22.04 LTS / 24.04 LTS (triển khai trên VM).
- **Database:** PostgreSQL phiên bản 15 hoặc 16.
- **Mô hình triển khai:** Tối thiểu 3 Nodes:
  - **Node 1 (`db-primary`):** Master/Primary DB.
  - **Node 2 (`db-standby`):** Physical Streaming Replication (Read Replica / DR).
  - **Node 3 (`db-monitor-backup`):** Node chạy PgBouncer, pgBackRest repo, Prometheus + Grafana.

---

## Giai đoạn 1: Chuẩn hóa cài đặt, Kiến trúc & Phân quyền bảo mật (Tuần 1 - 2)

**Mục tiêu:** Nắm vững cấu trúc lưu trữ của PostgreSQL, các tiến trình nền (Background Processes), cấu hình bảo mật tầng mạng/tài khoản và cơ chế kết nối.

### Bài Lab 1.1: Chuẩn hóa Storage & Triển khai Instance chuẩn Production
- Cấu hình phân vùng đĩa riêng biệt theo best practices:
  - Mount ổ SSD/NVMe riêng cho `pg_wal` (WAL partition) tách biệt với phân vùng base data (`/var/lib/postgresql/...`).
- Cài đặt PostgreSQL từ official PGDG repository.
- Thiết lập các thông số hệ điều hành ở mức kernel (`/etc/sysctl.conf`):
  - `vm.overcommit_memory = 2`, `vm.overcommit_ratio`
  - `vm.swappiness = 1` hoặc `10`
- Cấu hình Transparent Huge Pages (THP) sang `madvise` hoặc `disable`.
- Cấu hình giới hạn tài nguyên tiến trình qua `limits.conf` (`nofile`, `nproc`).

### Bài Lab 1.2: Bảo mật tầng mạng & RBAC (Role-Based Access Control)
- Cấu hình `pg_hba.conf`:
  - Chặn hoàn toàn truy cập trực tiếp từ user `postgres` qua mạng (chỉ cho phép `peer` hoặc `local` socket).
  - Sử dụng phương thức xác thực `scram-sha-256`.
  - Giới hạn dải CIDR cụ thể cho các môi trường (App, Analytics, Admin).
- Xây dựng ma trận phân quyền RBAC:
  - Tạo các Role phân tầng: `app_readonly`, `app_readwrite`, `migration_deployer`.
  - Áp dụng `ALTER DEFAULT PRIVILEGES` để tự động cấp quyền khi migrate bảng/schema mới mà không làm mất phân quyền của các app service.

### Tiêu chí nghiệm thu (DoD)
- Bản tài liệu checklist cấu hình OS/DB tiêu chuẩn (Golden Configuration).
- Chứng minh được tính năng auto-grant quyền cho bảng mới tạo bởi migration role cho read/write role.

---

## Giai đoạn 2: Sao lưu, Phục hồi & Disaster Recovery (Tuần 3 - 4)

**Mục tiêu:** Thành thạo cả Logical Backup lẫn Physical Backup/PITR, kiểm soát RPO/RTO và xử lý sự cố mất mát dữ liệu.

### Bài Lab 2.1: Triển khai Streaming Replication & Failover cơ bản
- Thiết lập Streaming Replication giữa Node 1 (Primary) và Node 2 (Standby) sử dụng replication slot vật lý.
- Phân tích sự khác biệt về hiệu năng và rủi ro giữa chế độ `synchronous_commit` (`on`, `off`, `remote_write`, `remote_apply`).
- Thực hiện switchover/failover thủ công: Thăng cấp Standby lên Primary (`pg_ctl promote`), sau đó dùng `pg_rewind` để biến Primary cũ thành Standby mà không cần dựng lại từ đầu.

### Bài Lab 2.2: Hệ thống Backup chuyên sâu với pgBackRest
- Cài đặt và cấu hình `pgBackRest` trên Node 3:
  - Thiết lập cơ chế đẩy WAL tự động qua `archive_command` (async/sync archiving).
  - Lập lịch tự động: Full backup (Chủ nhật), Differential/Incremental backup (Hàng ngày), Archive WAL liên tục.
  - Cấu hình mã hóa dữ liệu backup và nén (`zstd` / `lz4`).
- Tích hợp backup offsite: Viết script hoặc cấu hình đẩy backup sang Object Storage (S3 / Cloud Storage / MinIO).

### Bài Lab 2.3: Diễn tập tình huống khẩn cấp - Point-in-Time Recovery (PITR)
- **Kịch bản:** Vào lúc 14:35:10, một nhân sự dev vô tình chạy lệnh `DROP TABLE orders;` hoặc `UPDATE customer SET balance = 0;` mà không có mệnh đề `WHERE`.
- **Yêu cầu ứng viên:**
  - Xác định điểm dừng phục hồi (Recovery Target Time / LSN) dựa trên log hoặc WAL.
  - Khôi phục database về thời điểm 14:35:05 (ngay trước khi lệnh gây hại diễn ra).
  - Rút ra bảng tính RTO (thời gian khôi phục) và RPO (lượng dữ liệu thất thoát thực tế).

### Tiêu chí nghiệm thu (DoD)
- Khôi phục thành công dữ liệu đúng mốc thời gian chỉ định mà không làm gián đoạn các cụm cluster khác.
- Viết quy trình tài liệu SOP (Standard Operating Procedure) cho việc Restore & PITR.

---

## Giai đoạn 3: Tối ưu hóa, Quản lý tài nguyên & Maintenance (Tuần 5 - 6)

**Mục tiêu:** Hiểu rõ cơ chế MVCC, điều phối Memory/I/O, dọn dẹp bloat và tối ưu câu lệnh truy vấn chậm.

### Bài Lab 3.1: Performance Tuning (Memory & WAL Engine)
- Dựa trên thông số phần cứng của VM (ví dụ: 8 vCPU, 16GB RAM), tính toán và cấu hình các thông số tối ưu trong `postgresql.conf`:
  - `shared_buffers`, `effective_cache_size`, `work_mem`, `maintenance_work_mem`.
- Cấu hình WAL Checkpoint: `checkpoint_timeout`, `max_wal_size`, `checkpoint_completion_target = 0.9` để tránh I/O spikes.
- Thiết lập Connection Pooling với PgBouncer:
  - Cấu hình Transaction Pooling mode (`pool_mode = transaction`).
  - Phân tích các hạn chế của Transaction mode (Prepared Statements, Listen/Notify, Temp Tables) và phương án xử lý tương thích.

### Bài Lab 3.2: Cơ chế MVCC, Dead Tuples & Tối ưu Autovacuum
- Tạo một bảng có dung lượng lớn (10-20 triệu records), mô phỏng workload `UPDATE` liên tục để sinh ra Bloat (Dead tuples).
- Tinh chỉnh các tham số autovacuum ở cấp độ instance và cấp độ bảng:
  - `autovacuum_vacuum_cost_limit`, `autovacuum_vacuum_cost_delay`.
  - `autovacuum_vacuum_scale_factor`, `autovacuum_vacuum_threshold`.
- Thực hiện xử lý Bloat mà không gây downtime hay khóa bảng bằng `pg_repack`.

### Bài Lab 3.3: Điều tra và Tối ưu hóa Truy vấn (Query Tuning)
- Kích hoạt và cấu hình extension `pg_stat_statements` để bắt các slow queries.
- Đọc, phân tích Execution Plan (`EXPLAIN (ANALYZE, BUFFERS, VERBOSE)`):
  - Phân biệt và giải thích: Seq Scan, Index Scan, Index Only Scan, Bitmap Index Scan.
  - Xác định nguyên nhân tràn bộ nhớ tạm ra đĩa (`Sort Method: external merge Disk` do thiếu `work_mem`).
- Lựa chọn kiểu Index phù hợp (B-Tree, Partial Index, Expression Index, GiST/GIN) và giải quyết hiện tượng Index Bloat bằng `REINDEX CONCURRENTLY`.

### Tiêu chí nghiệm thu (DoD)
- Báo cáo phân tích trước/sau khi tuning cho ít nhất 3 query phức tạp (giảm thời gian thực thi, giảm Buffer Read).
- Giải trình được lý do lựa chọn thông số Memory mà không gây OOM-Killer từ Linux kernel.

---

## Giai đoạn 4: Giám sát, Cảnh báo & Vận hành Chuyên sâu (Tuần 7 - 8)

**Mục tiêu:** Xây dựng hệ thống cảnh báo sớm rủi ro (Observability) và diễn tập xử lý sự cố thực tế.

### Bài Lab 4.1: Triển khai Hệ thống Monitoring & Alerting
- Cài đặt Prometheus kết hợp với `postgres_exporter`.
- Xây dựng Dashboard trên Grafana bao gồm các metrics trọng yếu:
  - Connection saturation (% kết nối đang dùng / `max_connections`).
  - Replication lag (tính bằng Bytes và Thời gian độ trễ).
  - Cache Hit Ratio (yêu cầu > 99%).
  - Transaction Wraparound Risk (giám sát `age(datfrozenxid)`).
  - Disk I/O, CPU, Memory usage, Swap activity.
- Thiết lập cảnh báo (Alertmanager) gửi về Slack/Telegram/Email khi:
  - Replication lag > 100MB hoặc > 60 giây.
  - Dung lượng ổ chứa dữ liệu hoặc WAL > 85%.
  - Số lượng kết nối active chạm 80% ngưỡng cho phép.

### Bài Lab 4.2: Diễn tập Xử lý Sự cố Vận hành Thực tế (Troubleshooting Drills)
Giả lập sự cố trên lab để đánh giá phản xạ:
- **Tình huống A (Lock Contention):** Một transaction mở dài (`Idle in transaction`) giữ Exclusive Lock khiến hàng trăm connection khác bị treo theo dây chuyền.
  - **Yêu cầu:** Truy vấn `pg_stat_activity` và `pg_locks` để định danh Session/PID gốc và xử lý ngắt (`pg_terminate_backend`) một cách an toàn.
- **Tình huống B (WAL Filling Disk):** Do mạng đứt hoặc replication slot bị treo, `pg_wal` tăng đột biến chiếm 95% ổ cứng.
  - **Yêu cầu:** Phát hiện slot nào bị nghẽn, xử lý giải phóng không gian an toàn mà không làm hỏng cụm DB (không bao giờ dùng `rm -rf` bừa bãi trong thư mục WAL).
- **Tình huống C (Transaction ID Wraparound):** Cảnh báo tiệm cận ngưỡng Wraparound Failure.
  - **Yêu cầu:** Tiến hành `vacuum freeze` khẩn cấp và chuẩn hóa cấu hình tránh freeze hang.

### Tiêu chí nghiệm thu (DoD)
- Dashboard giám sát hoạt động đầy đủ, nhận diện được sự cố trước khi database sập.
- Xử lý trơn tru các tình huống diễn tập trong vòng 15-30 phút mà không gây data corruption.

---

## Thang điểm Đánh giá (100 điểm)

| Tiêu chí | Trọng số | Mô tả đánh giá |
| --- | --- | --- |
| Kiến trúc & Cài đặt chuẩn | 15% | Nắm chắc cấu trúc thư mục, kernel parameters, phân quyền an toàn, cấu hình đúng chuẩn. |
| Backup & Xử lý thảm họa (DR) | 30% | Khả năng tự chủ trong cấu hình Backup định kỳ, thực hiện PITR chính xác từng giây, hiểu sâu về WAL. |
| Tuning & Maintenance | 25% | Hiểu rõ MVCC, kiểm soát Bloat, tối ưu thông số bộ nhớ, đọc hiểu execution plan và index chuẩn xác. |
| Giám sát & Troubleshooting | 20% | Phản xạ xử lý lock, giải phóng WAL đầy đĩa, setup dashboard cảnh báo có ý nghĩa thực tế. |
| Kỹ năng viết tài liệu (SOPs) | 10% | Viết runbook chi tiết, mạch lạc, người khác đọc vào có thể làm theo khi có sự cố. |
