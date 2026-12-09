---
name: chaos-lab
description: Quy trình diễn tập sự cố có kiểm soát (Chaos Engineering Lab) cho cụm PostgreSQL trên pg-primary, pg-standby và pg-backup khi người dùng muốn thực hành xử lý lỗi, failover hoặc restore.
---

# Workflow: Diễn tập sự cố cụm PostgreSQL (`chaos-lab`)

## Cảnh báo an toàn & Quy tắc bắt buộc
- Skill này bao gồm các thao tác **chủ động gây gián đoạn dịch vụ hoặc mô phỏng lỗi** để thực hành vận hành DBA trên môi trường lab.
- Tuân thủ [GEMINI.md](../../../GEMINI.md): mọi lệnh từ xa phải dùng cú pháp `ssh -o BatchMode=yes -o ConnectTimeout=5 <tên-máy> "<câu-lệnh>"`.
- **Trước khi người dùng bấm duyệt chạy bất kỳ lệnh nào**, bắt buộc giải thích rõ ràng từng lệnh, tham số/cờ (`-`, `--`) và **tác động dự kiến** (chỉ đọc hay làm dừng dịch vụ/ngắt kết nối/thay đổi trạng thái).
- **Không tự ý chạy lệnh gây lỗi** nếu người dùng chưa chọn kịch bản diễn tập; không thực hiện các lệnh phá hủy dữ liệu không thể phục hồi.

## Các bước thực hiện

### 1. Xác nhận kịch bản & Kiểm tra Baseline trước khi diễn tập
- Hỏi người dùng xác nhận muốn thực hành kịch bản nào (hoặc đề xuất từ danh sách ở Bước 2).
- Ghi nhận trạng thái chuẩn (baseline) trước khi gây lỗi:
  - Trạng thái `postgresql@16-main` trên `pg-primary` và `pg-standby`.
  - Trạng thái `pg_stat_replication` trên `pg-primary` và `pg_stat_wal_receiver` trên `pg-standby`.
  - Dung lượng trống `/`, `/mnt/data80g` và RAM trên 3 máy (đặc biệt lưu ý `pg-standby` có `1.9Gi` RAM).
  - Nếu người dùng đồng ý, tạo/ghi nhận một mốc dữ liệu kiểm chứng (ví dụ bảng test và LSN hiện tại) để đối chiếu sau sự cố.

### 2. Thực thi 1 kịch bản sự cố có kiểm soát
- **Kịch bản A — Gián đoạn `pg-primary` (Primary Failure / Failover Drill)**:
  - Mô phỏng sập node chính bằng cách dừng `postgresql@16-main` trên `pg-primary`.
  - Quan sát log trên `pg-standby`, đánh giá điều kiện promote, và thực hành promote `pg-standby` thành primary mới nếu người dùng muốn diễn tập failover.
- **Kịch bản B — Mất kết nối/dừng `pg-standby` (Standby Outage & WAL Catch-up)**:
  - Tạm dừng `postgresql@16-main` trên `pg-standby` (hoặc chặn tạm cổng `5432` bằng tường lửa).
  - Phát sinh giao dịch ghi thử trên `pg-primary` và theo dõi lượng WAL giữ lại / replication slot trên `pg-primary`.
  - Mở lại `pg-standby` và quan sát quá trình đồng bộ bù (`catch-up`).
- **Kịch bản C — Gián đoạn đích lưu trữ Archive/Backup trên `pg-backup`**:
  - Mô phỏng lỗi không thể gửi WAL sang `pg-backup` (ví dụ tạm khóa quyền ghi thư mục đích hoặc dừng dịch vụ nhận archive).
  - Thực hiện `pg_switch_wal()` trên `pg-primary`, quan sát `pg_stat_archiver` (`failed_count`), cảnh báo trong log và sự tăng dung lượng `pg_wal`.
- **Kịch bản D — Diễn tập khôi phục từ Backup (Restore / PITR Drill)**:
  - Kiểm tra bản backup trên `pg-backup:/mnt/data80g` và thực hành khôi phục thử nghiệm sang một thư mục/cluster tách biệt để đo RTO và xác minh dữ liệu không bị hỏng.

### 3. Quan sát triệu chứng & Thu thập bằng chứng
Trong quá trình diễn tập, kiểm tra và ghi lại:
- Log PostgreSQL trên `pg-primary` và `pg-standby` (`/var/log/postgresql/` hoặc `journalctl`).
- Các view hệ thống: `pg_stat_replication`, `pg_stat_wal_receiver`, `pg_stat_archiver`, `pg_replication_slots`.
- Tài nguyên hệ thống (`df -h`, `free -h`) để phát hiện nghẽn đĩa hoặc thiếu RAM.

### 4. Khôi phục cụm về trạng thái bình thường (Recovery / Rollback)
- Hoàn tác tác nhân gây lỗi (khởi động lại dịch vụ đã dừng, gỡ rule chặn mạng, khôi phục quyền ghi trên `pg-backup`, xóa dữ liệu test tạm nếu có).
- Nếu đã promote `pg-standby` ở Kịch bản A: hướng dẫn/thực hiện đồng bộ lại node primary cũ thành standby mới (dùng `pg_rewind` hoặc `pg_basebackup`) sau khi được người dùng duyệt từng bước.
- Chạy lại kiểm tra tương tự `check-cluster` để xác nhận toàn cụm hoạt động ổn định trở lại.

### 5. Tổng kết diễn tập (Post-mortem)
Tóm tắt ngắn gọn:
- Kịch bản đã chạy và mốc thời gian.
- Dấu hiệu nhận biết sự cố (log, metric, trạng thái replication/archiver).
- Kết quả đối chiếu dữ liệu trước và sau sự cố (mất mát dữ liệu nếu có, thời gian khôi phục).
- Các điểm cần cải thiện trong cấu hình giám sát, backup hoặc tài nguyên của cụm.
