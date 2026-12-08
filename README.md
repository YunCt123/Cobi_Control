# Cobi Control

Ứng dụng desktop native viết bằng **Zig 0.17** và **nanoUI** dành cho tiệm bánh **Cobi Bread**, hỗ trợ giao diện tiếng Việt và tự động đổi sáng/tối (Dark Mode) theo hệ thống Windows.

## Tính năng (3 tab)

1. **Pomodoro** — Đồng hồ tập trung 25 phút / nghỉ 5 phút chạy theo đồng hồ thực (vẫn đúng giờ khi chuyển tab hoặc thu nhỏ cửa sổ), thanh tiến trình, tự chuyển chế độ kèm chuông hệ thống, đếm số phiên hoàn thành hôm nay.
2. **Shop** — Theo dõi cửa hàng trực tuyến Cobi Bread (`https://cobi-bread-be.onrender.com`): trạng thái backend + thời gian phản hồi (ms), tổng số sản phẩm đang bán, danh mục, chi nhánh, danh sách sản phẩm cuộn được với giá VND. Tự làm mới mỗi 30 giây và hỗ trợ đánh thức server cold start (timeout lần đầu 90 giây).
3. **Máy nhà** — Giám sát máy tính Windows đang chạy app qua Windows API (CPU %, RAM đã dùng/tổng, ổ C: còn trống), trạng thái 3 container Docker (`cobi_n8n`, `cobi_postgres`, `cobi_adminer`), và kiểm tra thông báo đơn hàng qua n8n Funnel (`https://yunpc.tail0842c0.ts.net`). Tự làm mới mỗi 5 giây.

## Yêu cầu môi trường

- **Zig 0.17.0**
- **nui CLI** (để kiểm tra, chạy test offscreen và chụp snapshot)

## Cách build và chạy

```powershell
# Build bản Debug
zig build

# Build bản Release (khuyên dùng hằng ngày)
zig build -Doptimize=ReleaseSafe

# Chạy ứng dụng (hoặc mở trực tiếp zig-out\bin\cobi_control.exe)
zig build run
```

## Kiểm thử và kiểm tra giao diện

```powershell
# Kiểm tra định dạng, giới hạn <= 600 dòng/file, build và chạy toàn bộ test
nui check --lines

# Chạy bộ test offscreen (không mở cửa sổ)
nui test

# Chụp giao diện ra PNG (không mở cửa sổ)
nui snapshot --out zig-out/snapshot.png --script "click:Bắt đầu;wait:5"
```

## Cấu trúc thư mục

```text
assets/
  app.rc            # Resource Windows (icon + tên hiển thị Cobi Control)
  cobi_control.ico  # Biểu tượng ứng dụng
src/
  main.zig          # Điểm vào: khởi tạo cửa sổ 720x480 và vòng lặp app
  app.zig           # State tổng, thanh 3 tab và điều phối làm mới dữ liệu nền
  tabs/
    pomodoro.zig    # State và giao diện tab Pomodoro
    shop.zig        # State và giao diện tab Shop
    pc.zig          # State và giao diện tab Máy nhà
  data/
    shop_api.zig    # Gọi HTTP, parse JSON cửa hàng Cobi Bread, format VND
    pc_stats.zig    # Windows API (CPU/RAM/ổ C:), docker ps, kiểm tra n8n
  tests.zig         # Bộ test hành vi offscreen và test fixture dữ liệu
```
