# Kế hoạch thử việc DBA – Task theo ngày/tuần

> **Ghi chú:** Bắt đầu **Thứ 6, 04/12/2026**. Mỗi "tuần thử việc" = 5 ngày làm việc **T6 → T5** (bỏ T7, CN).
> Web báo cáo chia theo **tuần ISO (T2 → CN)**, nên cột "Tuần web" cho biết task đó nhập vào báo cáo tuần nào. Độ khó: 1 (dễ) → 5 (khó).

## Tổng quan

| Tuần TV | Ngày | Nội dung |
|---|---|---|
| 1 | 04/12 – 10/12 | GĐ1 – Lab 1.1 + lý thuyết Lab 1.2 |
| 2 | 11/12 – 17/12 | GĐ1 – Lab 1.2 pg_hba + RBAC + Golden Config |
| 3 | 18/12 – 24/12 | Nghiệm thu GĐ1 + GĐ2 – Lab 2.1 Replication |
| 4 | 25/12 – 31/12 | Lab 2.1 pg_rewind + Lab 2.2 pgBackRest + Lab 2.3 PITR |
| 5 | 01/01 – 07/01 | SOP PITR + GĐ3 – Lab 3.1 PgBouncer + Lab 3.2 MVCC |
| 6 | 08/01 – 14/01 | pg_repack + Lab 3.3 Query Tuning |
| 7 | 15/01 – 21/01 | Báo cáo tuning + GĐ4 – Lab 4.1 Monitoring |
| 8 | 22/01 – 28/01 | Test alert + Lab 4.2 Drills + tổng kết |

---

## Tuần 1 (04/12 – 10/12)

| Ngày | Tuần web | Task | Độ khó | Trạng thái |
|---|---|---|---|---|
| T6 04/12 | 49 | Đọc syllabus, chuẩn bị 3 VM, cấu hình SSH key | 2 | ✅ |
| T2 07/12 | 50 | Lab 1.1: Phân vùng & mount ổ riêng `pg_wal`, cài PG16 từ PGDG | 3 | ✅ |
| T3 08/12 | 50 | Lab 1.1: `sysctl` (overcommit, swappiness), THP, `limits.conf` | 3 | ✅ |
| T4 09/12 | 50 | Lab 1.1: Thực hành lại lần 2, ghi chép checklist | 2 | ✅ |
| T5 10/12 | 50 | Lab 1.2: Lý thuyết `pg_hba.conf` (thứ tự rule, peer/scram, CIDR) | 2 | ✅ |

## Tuần 2 (11/12 – 17/12)

| Ngày | Tuần web | Task | Độ khó | Trạng thái |
|---|---|---|---|---|
| T6 11/12 | 50 | Cấu hình `pg_hba.conf`: chặn `postgres` qua mạng, scram-sha-256, CIDR App/Analytics/Admin; test | 3 | ✅ |
| T2 14/12 | 51 | Lý thuyết Role/Privilege/Ownership; tạo DB + schema lab | 2 | ✅ |
| T3 15/12 | 51 | Tạo `app_readonly`, `app_readwrite`, `migration_deployer` + ma trận quyền | 3 | ✅ |
| T4 16/12 | 51 | `ALTER DEFAULT PRIVILEGES`, chứng minh auto-grant bảng mới | 4 | ✅ |
| T5 17/12 | 51 | Viết checklist **Golden Configuration** OS/DB | 3 | ✅ |

## Tuần 3 (18/12 – 24/12)

| Ngày | Tuần web | Task | Độ khó |
|---|---|---|---|
| T6 18/12 | 51 | Ôn tập & demo DoD Giai đoạn 1 | 2 |
| T2 21/12 | 52 | Lý thuyết WAL/replication; user replication + slot vật lý | 3 |
| T3 22/12 | 52 | `pg_basebackup` dựng standby, kiểm tra `pg_stat_replication` | 3 |
| T4 23/12 | 52 | So sánh `synchronous_commit` bằng pgbench | 4 |
| T5 24/12 | 52 | Failover thủ công `pg_ctl promote` | 4 |

## Tuần 4 (25/12 – 31/12)

| Ngày | Tuần web | Task | Độ khó |
|---|---|---|---|
| T6 25/12 | 52 | `pg_rewind` primary cũ → standby | 5 |
| T2 28/12 | 53 | Cài pgBackRest trên pg-backup, stanza, `archive_command` | 4 |
| T3 29/12 | 53 | Lịch Full/Diff/Incr, mã hóa, nén zstd/lz4 | 4 |
| T4 30/12 | 53 | Đẩy backup offsite lên MinIO (S3) | 4 |
| T5 31/12 | 53 | Diễn tập PITR (DROP TABLE / UPDATE không WHERE) | 5 |

## Tuần 5 (01/01 – 07/01/2027)

| Ngày | Tuần web | Task | Độ khó |
|---|---|---|---|
| T6 01/01 | 53 | Tính RTO/RPO, viết **SOP Restore & PITR** *(nghỉ Tết thì dời sang 04/01)* | 3 |
| T2 04/01 | 01/2027 | Lab 3.1: Tham số memory (`shared_buffers`, `work_mem`…) | 3 |
| T3 05/01 | 01/2027 | PgBouncer `pool_mode=transaction` + hạn chế | 3 |
| T4 06/01 | 01/2027 | Lab 3.2: Bảng 10–20 triệu dòng, sinh bloat | 3 |
| T5 07/01 | 01/2027 | Tuning autovacuum cấp instance & bảng | 4 |

## Tuần 6 (08/01 – 14/01)

| Ngày | Tuần web | Task | Độ khó |
|---|---|---|---|
| T6 08/01 | 01/2027 | Xử lý bloat bằng `pg_repack` | 4 |
| T2 11/01 | 02/2027 | Bật `pg_stat_statements`, tìm slow query | 2 |
| T3 12/01 | 02/2027 | Đọc `EXPLAIN (ANALYZE, BUFFERS)`, các loại Scan | 4 |
| T4 13/01 | 02/2027 | Sort tràn đĩa / `work_mem`; chọn kiểu Index | 4 |
| T5 14/01 | 02/2027 | `REINDEX CONCURRENTLY`, tuning 3 query | 4 |

## Tuần 7 (15/01 – 21/01)

| Ngày | Tuần web | Task | Độ khó |
|---|---|---|---|
| T6 15/01 | 02/2027 | Báo cáo trước/sau tuning + giải trình memory chống OOM | 3 |
| T2 18/01 | 03/2027 | Prometheus + `postgres_exporter` + node_exporter | 3 |
| T3 19/01 | 03/2027 | Grafana: dashboard connection, cache hit | 3 |
| T4 20/01 | 03/2027 | Panel replication lag, wraparound, I/O/CPU/Swap | 4 |
| T5 21/01 | 03/2027 | Alertmanager → Telegram/Email | 4 |

## Tuần 8 (22/01 – 28/01)

| Ngày | Tuần web | Task | Độ khó |
|---|---|---|---|
| T6 22/01 | 03/2027 | Test kích hoạt cảnh báo, chụp bằng chứng | 3 |
| T2 25/01 | 04/2027 | Tình huống A: Lock contention | 4 |
| T3 26/01 | 04/2027 | Tình huống B: WAL đầy đĩa do slot treo | 5 |
| T4 27/01 | 04/2027 | Tình huống C: Transaction ID Wraparound | 5 |
| T5 28/01 | 04/2027 | Runbook 3 tình huống + báo cáo cuối kỳ | 3 |

> **Mẹo:** Mỗi task nên đính kèm ảnh chụp kết quả lệnh và ghi chú vướng mắc – phần tài liệu chiếm 10% điểm.
