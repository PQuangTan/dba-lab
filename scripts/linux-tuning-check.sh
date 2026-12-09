#!/usr/bin/env bash
# =============================================================================
# File: scripts/linux-tuning-check.sh
# Mục đích: Kiểm tra các thông số nhân Linux & lưu trữ tối ưu cho PostgreSQL
# Tính chất: CHỈ ĐỌC (Read-only) - Không thay đổi bất kỳ cấu hình hệ thống nào
# Cách chạy trên máy ảo Linux:
#   bash linux-tuning-check.sh
# =============================================================================

# Không dùng set -e để script tiếp tục kiểm tra các mục còn lại nếu một mục
# thiếu quyền đọc (ví dụ chạy bằng user thường thay vì root/postgres).
set -u

echo "============================================================"
echo " KIỂM TRA CẤU HÌNH NHÂN LINUX CHO POSTGRESQL ($(hostname))"
echo " Thời gian: $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "============================================================"

# -----------------------------------------------------------------------------
# 1. Kiểm tra thông số vm.overcommit_memory (và vm.overcommit_ratio)
# Giải thích:
#   - Đọc trực tiếp tệp ảo /proc/sys/vm/overcommit_memory trong kernel Linux.
#   - Giá trị 0 (mặc định): kernel tự ước lượng cấp phát bộ nhớ.
#   - Giá trị 2 (khuyến nghị cho DB server chuyên dụng): tắt overcommit để tránh
#     OOM Killer giết tiến trình PostgreSQL đột ngột khi thiếu RAM.
# -----------------------------------------------------------------------------
echo ""
echo "[1] vm.overcommit_memory & vm.overcommit_ratio"
if [ -r /proc/sys/vm/overcommit_memory ]; then
    echo "  vm.overcommit_memory = $(cat /proc/sys/vm/overcommit_memory)"
else
    echo "  Không đọc được /proc/sys/vm/overcommit_memory"
fi

if [ -r /proc/sys/vm/overcommit_ratio ]; then
    echo "  vm.overcommit_ratio  = $(cat /proc/sys/vm/overcommit_ratio)%"
fi

# -----------------------------------------------------------------------------
# 2. Kiểm tra thông số vm.swappiness
# Giải thích:
#   - Đọc /proc/sys/vm/swappiness để biết mức độ ưu tiên đẩy dữ liệu từ RAM
#     sang Swap của kernel (thang 0-100 hoặc 0-200).
#   - Với PostgreSQL, khuyến nghị đặt thấp (ví dụ 1 đến 10) để hạn chế swap
#     gây giảm hiệu năng đột ngột cho shared_buffers và các tiến trình backend.
# -----------------------------------------------------------------------------
echo ""
echo "[2] vm.swappiness"
if [ -r /proc/sys/vm/swappiness ]; then
    echo "  vm.swappiness = $(cat /proc/sys/vm/swappiness)"
else
    echo "  Không đọc được /proc/sys/vm/swappiness"
fi

# -----------------------------------------------------------------------------
# 3. Kiểm tra cấu hình giới hạn tài nguyên (limits.conf & systemd limits)
# Giải thích:
#   - Lọc các dòng cấu hình hiệu lực (bỏ dòng trống và comment #) trong
#     /etc/security/limits.conf và thư mục /etc/security/limits.d/*.conf.
#   - Kiểm tra thêm giới hạn thực tế của dịch vụ systemd postgresql@16-main
#     (vì dịch vụ chạy qua systemd thường đọc LimitNOFILE/LimitMEMLOCK trực tiếp
#     từ unit systemd thay vì /etc/security/limits.conf).
# -----------------------------------------------------------------------------
echo ""
echo "[3] Cấu hình limits.conf & Giới hạn dịch vụ PostgreSQL"
echo "  --- /etc/security/limits.conf (dòng đang kích hoạt) ---"
if [ -r /etc/security/limits.conf ]; then
    grep -Ev '^\s*($|#)' /etc/security/limits.conf || echo "  (Không có dòng cấu hình tùy chỉnh nào)"
else
    echo "  Không đọc được /etc/security/limits.conf"
fi

if [ -d /etc/security/limits.d ]; then
    echo "  --- /etc/security/limits.d/*.conf ---"
    # Liệt kê và lọc các dòng không phải comment trong thư mục limits.d
    grep -Ev '^\s*($|#)' /etc/security/limits.d/*.conf 2>/dev/null || echo "  (Không có tệp cấu hình tùy chỉnh nào trong limits.d)"
fi

if command -v systemctl >/dev/null 2>&1; then
    echo "  --- Giới hạn thực tế trên systemd (nếu có postgresql@16-main) ---"
    # Lấy các tham số giới hạn file descriptor, tiến trình và khóa bộ nhớ của PostgreSQL
    systemctl show postgresql@16-main -p LimitNOFILE -p LimitNPROC -p LimitMEMLOCK 2>/dev/null || true
fi

# -----------------------------------------------------------------------------
# 4. Kiểm tra trạng thái tắt Transparent Huge Pages (THP)
# Giải thích:
#   - Transparent Huge Pages (THP) có thể gây tăng độ trễ và phân mảnh bộ nhớ
#     với cơ sở dữ liệu OLTP như PostgreSQL; khuyến nghị đặt ở chế độ [never].
#   - Đọc /sys/kernel/mm/transparent_hugepage/enabled và .../defrag: giá trị nằm
#     trong dấu ngoặc vuông [...] là trạng thái đang kích hoạt hiện tại.
#   - Đọc thêm thông tin HugePages tĩnh trong /proc/meminfo để đối chiếu.
# -----------------------------------------------------------------------------
echo ""
echo "[4] Trạng thái Transparent Huge Pages (THP)"
if [ -r /sys/kernel/mm/transparent_hugepage/enabled ]; then
    echo "  THP enabled: $(cat /sys/kernel/mm/transparent_hugepage/enabled)"
else
    echo "  Không tìm thấy /sys/kernel/mm/transparent_hugepage/enabled"
fi

if [ -r /sys/kernel/mm/transparent_hugepage/defrag ]; then
    echo "  THP defrag : $(cat /sys/kernel/mm/transparent_hugepage/defrag)"
fi

if [ -r /proc/meminfo ]; then
    echo "  --- Thông tin HugePages trong /proc/meminfo ---"
    grep -i 'huge' /proc/meminfo
fi

# -----------------------------------------------------------------------------
# 5. Kiểm tra điểm gắn ổ đĩa cho pg_wal và hệ thống tệp
# Giải thích:
#   - Tách pg_wal (Write-Ahead Log) ra phân vùng/đĩa riêng giúp tránh nghẽn I/O
#     với dữ liệu chính và tránh đầy đĩa gốc gây sập database.
#   - Kiểm tra xem thư mục pg_wal mặc định (/var/lib/postgresql/*/main/pg_wal)
#     có phải symlink sang đĩa khác (ví dụ /mnt/data80g) hay không.
#   - Dùng findmnt / df -hT để xem điểm gắn (mount point), loại filesystem
#     (ext4/xfs) và dung lượng còn trống của thư mục dữ liệu, /mnt/data80g và /.
# -----------------------------------------------------------------------------
echo ""
echo "[5] Điểm gắn ổ đĩa cho pg_wal & phân vùng lưu trữ"

# Tìm các thư mục pg_wal chuẩn trên Debian/Ubuntu hoặc đường dẫn tùy chỉnh
found_wal=0
for wal_path in /var/lib/postgresql/*/main/pg_wal /mnt/data80g/*/pg_wal /mnt/data80g/pg_wal; do
    if [ -e "$wal_path" ] || [ -L "$wal_path" ]; then
        found_wal=1
        echo "  Phát hiện đường dẫn: $wal_path"
        # Kiểm tra xem pg_wal có phải symbolic link sang phân vùng khác không
        ls -ld "$wal_path" 2>/dev/null || echo "  (Không đủ quyền ls -ld trực tiếp; thử chạy bằng sudo nếu cần)"
        if command -v readlink >/dev/null 2>&1; then
            resolved_wal="$(readlink -f "$wal_path" 2>/dev/null || true)"
            if [ -n "$resolved_wal" ]; then
                echo "  Đường dẫn thực tế  : $resolved_wal"
                df -hT "$resolved_wal" 2>/dev/null || true
            fi
        fi
    fi
done

if [ "$found_wal" -eq 0 ]; then
    echo "  Không truy cập được hoặc chưa thấy thư mục pg_wal ở đường dẫn chuẩn"
    echo "  (Lưu ý: nếu chạy bằng user thường, /var/lib/postgresql/*/main bị giới hạn quyền 0700 cho user postgres)."
fi

echo "  --- Tổng quan các điểm gắn ổ đĩa chính (df -hT) ---"
# Chỉ hiển thị các filesystem vật lý phổ biến (ext4, xfs, btrfs, nfs), bỏ tmpfs/loop
df -hT -x tmpfs -x devtmpfs -x squashfs 2>/dev/null || df -hT

echo ""
echo "============================================================"
echo " HOÀN TẤT KIỂM TRA (CHỈ ĐỌC - KHÔNG THAY ĐỔI HỆ THỐNG)"
echo "============================================================"
