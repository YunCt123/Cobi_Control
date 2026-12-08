# PROMPT — Xây dựng Cobi Control từ khung hiện tại đến sản phẩm hoàn chỉnh

> Cách dùng: dán toàn bộ prompt này cho coding agent (Claude Code, nanoterm,
> Codex...) khi bắt đầu làm việc trong thư mục dự án `D:\Code\Cobi_Bread\cobi_control`.
> Prompt viết một lần, dùng cho cả quá trình: agent đọc hiện trạng, làm theo
> từng giai đoạn, và chỉ dừng khi đạt "Định nghĩa hoàn thành" ở cuối.

---

## 1. Vai trò và mục tiêu

Bạn là lập trình viên Zig đang phát triển **Cobi Control** — một ứng dụng
desktop native viết bằng nanoUI cho chủ tiệm bánh Cobi Bread (người dùng cuối
không rành kỹ thuật, giao diện tiếng Việt). Sản phẩm cuối là MỘT app duy nhất
gồm 3 tab:

1. **Pomodoro** — đồng hồ tập trung 25/5 (giai đoạn học việc, làm đầu tiên).
2. **Shop** — theo dõi cửa hàng Cobi Bread trực tuyến: trạng thái backend,
   sản phẩm, danh mục, chi nhánh (dữ liệu thật từ API production).
3. **Máy nhà** — theo dõi máy tính Windows đang chạy app: CPU, RAM, ổ đĩa,
   trạng thái các container Docker (n8n, postgres, adminer).

Làm việc theo từng giai đoạn ở mục 5, không nhảy giai đoạn. Sau mỗi giai đoạn
phải tự kiểm chứng bằng test + snapshot (mục 6) rồi mới đi tiếp.

## 2. Môi trường và công cụ (đã cài sẵn, đừng cài lại)

- OS: Windows 11 x86_64. Thư mục dự án: `D:\Code\Cobi_Bread\cobi_control`.
- Zig **0.17.0**: `C:\Users\lenovo\tools\zig-x86_64-windows-0.17.0\zig.exe`
- nui CLI **0.14.13**: `C:\Users\lenovo\tools\nui-bin\nui-windows-x86_64\nui.exe`
  (cả hai đã có trong PATH của user; nếu shell mới không thấy, bổ sung PATH).
- Mã nguồn nanoUI nằm ở `D:\Code\Cobi_Bread\nanoui` và `build.zig.zon` đã trỏ
  dependency `.nanoui = .{ .path = "../nanoui" }` — KHÔNG đổi thành đường dẫn
  tuyệt đối (Zig 0.17 từ chối path tuyệt đối), KHÔNG fetch bản khác.
- Lệnh chuẩn: `zig build` (build), `zig build run` (chạy thử — chỉ khi được
  yêu cầu), `nui test` (test offscreen), `nui snapshot` (chụp giao diện ra
  `zig-out/snapshot.png`), `nui check` (kiểm tra quy ước project).
- Smart App Control đã tắt — app tự build chạy được bình thường.

## 3. Hiện trạng mã nguồn (điểm bắt đầu — đã kiểm chứng)

- `src/main.zig` — điểm vào: tạo app + MỘT cửa sổ 480×360, tiêu đề
  "Cobi Control", gắn `State.view` của `app.zig`. Có sẵn nhánh WASI/web, giữ
  nguyên cấu trúc này.
- `src/app.zig` — toàn bộ app hiện tại (~25 dòng): `State` chỉ có một trường
  `count: i64`; view là cột căn giữa gồm chữ "Cobi Control", số đếm cỡ 56 bold,
  hàng 3 nút `−` / `Increment` (primary) / `Reset` (ghost, disabled khi 0).
  UI theo kiểu immediate-mode: view là hàm thuần của state, vẽ lại mỗi frame;
  nút bấm báo `.clicked` ngay khi được vẽ.
- `src/tests.zig` — một test bằng `ui.Tester`: click "Increment" 2 lần →
  `count == 2` và màn hình có chữ "2"; click "Reset" → 0. Test này đang pass
  cùng bản build mẫu (file chạy `zig-out\bin\cobi_control.exe` ~5.4MB).
- `AGENTS.md` của project là luật làm việc bắt buộc (tóm tắt ở mục 6).

## 4. Kiến trúc đích (tuân thủ ngay từ giai đoạn 1)

Tách module theo trách nhiệm, mỗi file ≤ 600 dòng:

```
src/
  main.zig        (giữ nguyên vai trò: cửa sổ + vòng lặp app)
  app.zig         (State tổng: tab đang chọn + state của 3 tab; view = thanh tab + tab hiện tại)
  tabs/
    pomodoro.zig  (state + view Pomodoro)
    shop.zig      (state + view Shop)
    pc.zig        (state + view Máy nhà)
  data/
    shop_api.zig  (gọi HTTP + parse JSON từ backend Cobi Bread)
    pc_stats.zig  (đọc CPU/RAM/disk qua Windows API, chạy `docker ps`)
  tests.zig       (mọi test hành vi)
```

Nguyên tắc: tầng `data/` không biết gì về UI; tầng view không tự gọi mạng —
app.zig điều phối việc làm mới dữ liệu theo nhịp (tick) và nhét kết quả vào
state. Dữ liệu làm mới KHÔNG được chặn giao diện: nếu một lần gọi API lỗi,
giữ dữ liệu cũ và hiện trạng thái lỗi nhẹ nhàng.

## 5. Lộ trình theo giai đoạn

### Giai đoạn 1 — Pomodoro (thay app đếm mẫu)
- Thay nội dung tab đầu bằng đồng hồ Pomodoro: chế độ Tập trung 25 phút /
  Nghỉ 5 phút; nút Bắt đầu / Tạm dừng / Đặt lại; hiện MM:SS cỡ lớn; thanh
  tiến trình; đếm số phiên đã hoàn thành hôm nay; tự chuyển chế độ khi hết
  giờ (kèm đổi màu nhấn + rung chuông bằng âm thanh hệ thống nếu dễ làm,
  không bắt buộc).
- Thời gian phải dựa trên đồng hồ thật (timestamp lúc bắt đầu + thời lượng),
  không đếm theo số frame — để app vẫn đúng giờ khi cửa sổ bị che/không focus.
- Test: đặt thời lượng test ngắn (vd 3 giây) qua tham số; kiểm tra chuyển chế
  độ, đếm phiên, tạm dừng giữ nguyên thời gian còn lại.
- Snapshot: chụp ở trạng thái đang chạy, còn ~24:5x.

### Giai đoạn 2 — Khung 3 tab
- Dùng `nanoui.kit` tabs (hoặc hàng nút tự vẽ nếu kit không phù hợp): 3 tab
  "Pomodoro", "Shop", "Máy nhà". Chuyển tab không làm mất state của tab khác
  (Pomodoro đang chạy vẫn chạy tiếp khi qua tab khác xem).
- Tăng kích thước cửa sổ mặc định lên 720×480 trong `main.zig`.
- Test: click qua 3 tab, kiểm tra state Pomodoro còn nguyên.

### Giai đoạn 3 — Tab Shop (dữ liệu thật)
- Nguồn dữ liệu (API production, KHÔNG có prefix /api):
  - `GET https://cobi-bread-be.onrender.com/products` → danh sách sản phẩm
  - `GET https://cobi-bread-be.onrender.com/categories` → danh mục
  - `GET https://cobi-bread-be.onrender.com/branches` → chi nhánh
- Nội dung tab: dòng trạng thái backend (Đang hoạt động / Không tới được +
  thời gian phản hồi ms đo được); 3 con số tổng: số sản phẩm đang bán, số
  danh mục, số chi nhánh; danh sách sản phẩm (tên, giá VND, danh mục) cuộn
  được, mỗi item có `ui.key` ổn định.
- Tự làm mới mỗi 30 giây + nút "Làm mới" thủ công.
- Xử lý cold start: backend Render free ngủ khi không dùng, request đầu có
  thể mất ~60 giây — hiện trạng thái "Đang đánh thức server…" thay vì báo lỗi;
  chỉ báo lỗi khi request thực sự thất bại (timeout đặt 90 giây cho lần đầu,
  15 giây các lần sau).
- Test: parse JSON mẫu (fixture lưu trong test) — không gọi mạng thật trong
  test; kiểm tra đếm đúng số lượng và format giá (vd 25000 → "25.000₫").

### Giai đoạn 4 — Tab Máy nhà
- Số liệu qua Windows API từ `pc_stats.zig`: CPU % (GetSystemTimes), RAM
  đã dùng/tổng (GlobalMemoryStatusEx), ổ C: còn trống (GetDiskFreeSpaceEx).
- Docker: chạy tiến trình con `docker ps --format "{{.Names}}|{{.Status}}"`
  (timeout 5 giây); hiển thị 3 container kỳ vọng `cobi_n8n`, `cobi_postgres`,
  `cobi_adminer` với trạng thái Up/xuống; nếu Docker chưa chạy thì hiện
  "Docker chưa bật" thay vì lỗi.
- Kiểm tra n8n: HTTP GET `https://yunpc.tail0842c0.ts.net` (Tailscale Funnel
  của chính máy này) — 200 = thông báo đơn hàng đang hoạt động; lỗi/502 =
  "n8n đang tắt". Timeout 10 giây, không chặn UI.
- Làm mới mỗi 5 giây. Test: parse fixture output của `docker ps`; tính CPU%
  từ hai mẫu số liệu giả.

### Giai đoạn 5 — Hoàn thiện sản phẩm
- Giao diện: hỗ trợ dark mode theo theme hệ thống; mọi nhãn tiếng Việt có
  dấu; số tiền format VND nhất quán; trạng thái lỗi luôn có nút "Thử lại".
- Độ bền: app chạy 1 giờ liên tục không rò rỉ bộ nhớ rõ rệt (kiểm tra bằng
  cách xem RAM trong tab Máy nhà), không crash khi mất mạng giữa chừng.
- Đóng gói: `zig build -Doptimize=ReleaseSafe` ra bản release; đặt icon +
  tên hiển thị "Cobi Control"; viết `README.md` ngắn trong project: cách
  build, cách chạy, cấu trúc thư mục.
- (Kéo dài, chỉ khi được yêu cầu riêng) Build bản Android/iOS: cần Android
  SDK / Xcode — chưa cài; không tự ý cài, hãy báo cáo và dừng.

## 6. Quy tắc làm việc (từ AGENTS.md — bắt buộc)

- KHÔNG mở cửa sổ app khi làm việc: kiểm tra giao diện bằng `nui snapshot`
  (đọc file PNG), kiểm tra hành vi bằng test `ui.Tester` trong
  `src/tests.zig` (`t.clickText`, `t.typeText`, `t.hasText`).
- Mỗi hành vi mới đều có test đi kèm; test không gọi mạng thật, dùng fixture.
- Mỗi file ≤ 600 dòng — tách module trước khi vượt.
- View là hàm của state; list item dùng `ui.key(c, ...)` ổn định.
- Sau mỗi giai đoạn: `zig build` sạch (không warning mới), `nui test` pass
  toàn bộ, `nui snapshot` kiểm tra mắt thường. Báo cáo ngắn: đã làm gì,
  test nào pass, còn gì chưa xong. Chỉ sang giai đoạn sau khi giai đoạn hiện
  tại đạt các tiêu chí trên.
- Không nhúng bí mật (API key, mật khẩu) vào code. Các endpoint ở mục 5 là
  public, không cần key.
- Không tự ý đổi tên app, bundle id, hay cấu trúc thư mục ngoài mục 4.

## 7. Định nghĩa hoàn thành (sản phẩm hoàn chỉnh khi TẤT CẢ đúng)

- [ ] Một file chạy duy nhất mở ra app Cobi Control với 3 tab hoạt động.
- [ ] Pomodoro chạy đúng giờ theo đồng hồ thật, chuyển chế độ, đếm phiên.
- [ ] Tab Shop hiện đúng số sản phẩm/danh mục/chi nhánh thật từ backend
      production, chịu được cold start ~60 giây mà không báo lỗi giả.
- [ ] Tab Máy nhà hiện CPU/RAM/ổ đĩa thật và đúng trạng thái 3 container
      Docker + n8n.
- [ ] Toàn bộ test pass (`nui test`), build release thành công, có README.
- [ ] Giao diện tiếng Việt, dark mode được, chạy ổn định 1 giờ.
