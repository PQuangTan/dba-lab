-- =============================================================================
-- File: scripts/healthcheck.sql
-- Mục đích: Kiểm tra nhanh sức khỏe PostgreSQL 15/16 (chỉ đọc - read-only)
-- Gồm 4 phần:
--   1. Trạng thái đồng bộ Replication (pg_stat_replication)
--   2. Các tiến trình đang bị khóa / chờ khóa (pg_locks + pg_stat_activity)
--   3. Tỷ lệ đọc cache từ RAM (pg_statio_user_tables)
--   4. Dung lượng các database trên cụm (pg_database)
-- Cách chạy ví dụ trên máy ảo:
--   sudo -u postgres psql -f healthcheck.sql
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. KIỂM TRA TRẠNG THÁI ĐỒNG BỘ REPLICATION (chỉ có dữ liệu trên Primary)
-- Giải thích:
--   - pg_is_in_recovery(): Trả về false nếu là Primary, true nếu là Standby.
--   - pg_stat_replication: Liệt kê các Standby đang kết nối nhận WAL.
--   - sent_lsn / write_lsn / flush_lsn / replay_lsn: Vị trí WAL đã gửi, ghi,
--     flush xuống đĩa và replay trên Standby.
--   - write_lag / flush_lag / replay_lag: Độ trễ thời gian tương ứng.
--   - replay_lag_bytes: Độ trễ tính theo byte giữa WAL hiện tại của Primary
--     và WAL đã replay trên Standby (chỉ tính khi không ở chế độ recovery).
-- -----------------------------------------------------------------------------
SELECT
    pg_is_in_recovery() AS is_standby_recovery;

SELECT
    pid,
    usename,
    application_name,
    client_addr,
    state,
    sync_state,
    sent_lsn,
    write_lsn,
    flush_lsn,
    replay_lsn,
    write_lag,
    flush_lag,
    replay_lag,
    CASE
        WHEN NOT pg_is_in_recovery()
        THEN pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)
    END AS replay_lag_bytes
FROM pg_stat_replication
ORDER BY application_name, client_addr;

-- -----------------------------------------------------------------------------
-- 2. KIỂM TRA TIẾN TRÌNH ĐANG BỊ KHÓA (LOCK)
-- Giải thích:
--   - Kết hợp pg_stat_activity và pg_locks với điều kiện NOT l.granted để lọc
--     các phiên làm việc đang phải đứng chờ cấp lock.
--   - pg_blocking_pids(a.pid): Trả về mảng PID của các phiên đang giữ lock
--     gây chặn phiên hiện tại.
--   - locktype, lock_mode, locked_relation: Loại khóa, chế độ khóa và đối tượng
--     (bảng/index) bị khóa trong database đang kết nối.
--   - wait_duration: Thời gian câu lệnh đã phải chờ.
-- -----------------------------------------------------------------------------
SELECT
    a.pid AS blocked_pid,
    a.usename AS blocked_user,
    a.datname AS database_name,
    pg_blocking_pids(a.pid) AS blocking_pids,
    l.locktype,
    l.mode AS lock_mode,
    l.relation::regclass AS locked_relation,
    a.wait_event_type,
    a.wait_event,
    now() - a.query_start AS wait_duration,
    left(a.query, 200) AS blocked_query
FROM pg_stat_activity a
JOIN pg_locks l ON a.pid = l.pid
WHERE NOT l.granted
ORDER BY wait_duration DESC;

-- -----------------------------------------------------------------------------
-- 3. KIỂM TRA TỶ LỆ ĐỌC CACHE TỪ RAM (BUFFER CACHE HIT RATIO)
-- Giải thích:
--   - pg_statio_user_tables thống kê số block đọc từ shared buffers (RAM: *_hit)
--     so với số block phải đọc từ đĩa/OS cache (*_read) của các bảng user
--     trong database hiện tại đang kết nối.
--   - Truy vấn 3a tính tổng tỷ lệ toàn database (mục tiêu thường >= 99% với OLTP).
--   - Truy vấn 3b liệt kê chi tiết top 20 bảng có lượng đọc từ đĩa cao nhất để
--     dễ phát hiện bảng thiếu index hoặc shared_buffers chưa đủ.
--   - NULLIF(..., 0) dùng để tránh lỗi chia cho 0 với bảng chưa có truy cập.
-- -----------------------------------------------------------------------------

-- 3a. Tổng tỷ lệ Cache Hit của các bảng user và index trong database hiện tại
SELECT
    COALESCE(SUM(heap_blks_hit), 0) AS total_heap_hit,
    COALESCE(SUM(heap_blks_read), 0) AS total_heap_read,
    ROUND(
        100.0 * SUM(heap_blks_hit) / NULLIF(SUM(heap_blks_hit + heap_blks_read), 0),
        2
    ) AS heap_cache_hit_pct,
    COALESCE(SUM(idx_blks_hit), 0) AS total_idx_hit,
    COALESCE(SUM(idx_blks_read), 0) AS total_idx_read,
    ROUND(
        100.0 * SUM(idx_blks_hit) / NULLIF(SUM(idx_blks_hit + idx_blks_read), 0),
        2
    ) AS idx_cache_hit_pct
FROM pg_statio_user_tables;

-- 3b. Chi tiết tỷ lệ Cache Hit theo từng bảng (ưu tiên bảng đọc đĩa nhiều nhất)
SELECT
    schemaname,
    relname AS table_name,
    heap_blks_hit,
    heap_blks_read,
    ROUND(
        100.0 * heap_blks_hit / NULLIF(heap_blks_hit + heap_blks_read, 0),
        2
    ) AS heap_hit_pct,
    idx_blks_hit,
    idx_blks_read,
    ROUND(
        100.0 * idx_blks_hit / NULLIF(idx_blks_hit + idx_blks_read, 0),
        2
    ) AS idx_hit_pct
FROM pg_statio_user_tables
ORDER BY (COALESCE(heap_blks_read, 0) + COALESCE(idx_blks_read, 0)) DESC, relname
LIMIT 20;

-- -----------------------------------------------------------------------------
-- 4. KIỂM TRA DUNG LƯỢNG CÁC DATABASE
-- Giải thích:
--   - pg_database chứa danh sách các database trên cụm PostgreSQL.
--   - pg_database_size(d.datname): Tính tổng dung lượng (byte) của database.
--   - pg_size_pretty(...): Định dạng dung lượng sang đơn vị dễ đọc (MB, GB).
--   - Lọc datistemplate = false để bỏ qua các database mẫu (template0, template1)
--     hoặc bỏ điều kiện WHERE nếu muốn xem toàn bộ.
-- -----------------------------------------------------------------------------
SELECT
    d.datname AS database_name,
    pg_get_userbyid(d.datdba) AS owner,
    pg_encoding_to_char(d.encoding) AS encoding,
    pg_size_pretty(pg_database_size(d.datname)) AS size_pretty,
    pg_database_size(d.datname) AS size_bytes
FROM pg_database d
WHERE d.datistemplate = false
ORDER BY pg_database_size(d.datname) DESC;
