# VPN5G.ONLINE App (Hiddify / sing-box Core)

Ứng dụng VPN chính thức cho hệ thống **vpn5g.online** (V2Board), sử dụng lõi **sing-box 1.14.4 (`libbox`)** giống hệt lõi của app **Hiddify** & **sing-box**.

## Tính năng
- Đăng nhập trực tiếp bằng tài khoản trên `https://vpn5g.online` (`POST /api/v1/passport/auth/login`).
- Tự động tải thông tin gói VPN, dung lượng đã dùng/còn lại, ngày hết hạn, SNI đang dùng và số thiết bị online (`GET /api/v1/user/getSubscribe`).
- Tự động tải danh sách máy chủ theo định dạng **Hiddify / sing-box** (`?flag=hiddify`), hỗ trợ sẵn **TLS Certificate Public Key Pinning (`certificate_public_key_sha256`)** và SNI SoftBank/LINEMO cho Trojan, VMess, VLESS, Shadowsocks, Hysteria/Hysteria2.
- Ping nhanh toàn bộ máy chủ, tự chọn máy chủ nhanh nhất, làm mới danh sách máy chủ 1 chạm.
- Giao diện kết nối hiện đại kiểu Hiddify/sing-box kèm nút xem nhật ký chẩn đoán (`Copy log`).

## Build tự động APK & IPA qua GitHub Actions
Push toàn bộ thư mục `vpn5g-app/` lên GitHub → vào tab **Actions** → chạy workflow **`Build VPN5G.ONLINE (Hiddify/sing-box APK & IPA)`**:
- `VPN5G.ONLINE-Android-APK`: gồm bản Universal, `arm64-v8a` và `armeabi-v7a`.
- `VPN5G.ONLINE-iOS-IPA`:
  - `VPN5G.ONLINE-TrollStore.ipa`: đã ký ad-hoc kèm đầy đủ quyền App Groups + Network Extension cho **TrollStore**.
  - `VPN5G.ONLINE-ESign-unsigned.ipa`: file chưa ký để ký bằng chứng chỉ P12/Mobileprovision trên **ESign**.
