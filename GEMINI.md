# Hướng dẫn vận hành cụm PostgreSQL trên Linux từ Windows 10

## Môi trường & Hạ tầng
- **Máy trạm điều khiển**: Windows 10.
- **Cụm máy ảo Linux PostgreSQL** (truy cập qua SSH):
  - `pg-primary`
  - `pg-standby`
  - `pg-backup`

## Quy tắc thực thi lệnh từ xa
1. Mỗi khi được yêu cầu kiểm tra hoặc cấu hình trên các máy ảo, sử dụng cú pháp:
   ```powershell
   ssh -o BatchMode=yes -o ConnectTimeout=5 <tên-máy> "<câu-lệnh>"
   ```
   Trong đó `<tên-máy>` là `pg-primary`, `pg-standby`, hoặc `pg-backup`.
2. **BẮT BUỘC kèm tham số chống treo cho mọi lệnh SSH**:
   - Mọi lệnh SSH tới 3 máy ảo phải **luôn** kèm tham số `-o BatchMode=yes -o ConnectTimeout=5` (ví dụ: `ssh -o BatchMode=yes -o ConnectTimeout=5 pg-primary "df -h"`).
   - Mục đích: báo lỗi ngay sau 5 giây nếu mất kết nối hoặc thiếu SSH key (tắt hỏi mật khẩu tương tác), tuyệt đối không để treo tiến trình.
3. **BẮT BUỘC trước khi người dùng bấm duyệt chạy lệnh**:
   - Giải thích cặn kẽ, rõ ràng từng câu lệnh (cả lệnh `ssh` lẫn các lệnh chạy bên trong máy ảo) bằng tiếng Việt dễ hiểu.
   - Giải thích chi tiết ý nghĩa của **từng tham số** và **từng cờ** (dạng `-...`, `--...`) xuất hiện trong câu lệnh.
   - Nêu rõ tác động dự kiến của câu lệnh (chỉ đọc/kiểm tra hay có thay đổi cấu hình/trạng thái hệ thống) trước khi thực thi.
