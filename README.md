# Phát hiện chuyển động bằng camera OV7670 trên FPGA Arty A7-35T

**Nguyễn Thu Hoan · DT070118**  
Thực tập cơ sở 2 · Khoa Điện tử – Vi mạch · Học viện Kỹ thuật Mật mã  
Giảng viên hướng dẫn: ThS. Nguyễn Thanh Ngọc

**[Báo cáo PDF](report/BAOCAO_TTCS2_OV7670_Motion_Detection.pdf) · [Xem video trên Google Drive](https://drive.google.com/drive/folders/1nl9cmtDLoie6WBKWKzj9TK7MWF1jhWGU?usp=sharing) · [Video MP4 trong kho](video/Test_OV7670_Motion_Detection.mp4) · [Mã nguồn VHDL](rtl/)**

FPGA thu ảnh từ camera OV7670, so sánh hai khung hình liên tiếp và vẽ viền đỏ quanh vùng có chuyển động trên màn hình VGA. Khi bàn tay dừng lại, viền đỏ và đèn cảnh báo LD3 tắt dù bàn tay vẫn còn trong ảnh.

## Kiểm thử trên phần cứng

| Bàn tay đang di chuyển | Bàn tay giữ yên |
|:---:|:---:|
| [![Viền đỏ bao quanh vùng chuyển động trên màn hình VGA](images/chuyen-dong.jpeg)](images/chuyen-dong.jpeg) | [![Bàn tay vẫn hiện trên màn hình sau khi viền đỏ tắt](images/giu-yen.jpeg)](images/giu-yen.jpeg) |

Trong thư mục Google Drive, chọn **Test_OV7670_Motion_Detection.mp4** để xem quá trình thử nghiệm. Hai ảnh trên tương ứng với Hình 3.16 trong báo cáo.

## Nguyên lý hoạt động

- **Cấu hình và thu ảnh.** FPGA cấp xung XCLK, ghi 78 cặp địa chỉ và dữ liệu qua SCCB. Khối thu ghép hai byte thành một điểm ảnh RGB444 và ghi 76.800 điểm ảnh của mỗi khung 320 × 240 vào BRAM.
- **Phát hiện chuyển động.** Mạch lấy một mẫu trong mỗi ô 2 × 2 và tính độ sáng theo `Y = R + 2G + B`. Trên lưới 160 × 120, một mẫu được tính là thay đổi khi chênh lệch tuyệt đối đạt 8. Khi có ít nhất 96 mẫu thay đổi, mạch bật cờ và chốt bốn tọa độ biên.
- **Hiển thị và cảnh báo.** Bộ điều khiển VGA phóng ảnh lên 640 × 480 và cập nhật khung bao ở ranh giới khung hình. Viền đỏ dày hai điểm ảnh được tạo ở đầu ra VGA, không ghi vào bộ đệm ảnh. Đèn RGB LD3 báo chuyển động bằng kênh đỏ.

Do thuật toán dựa vào độ sáng, thay đổi ánh sáng trên diện rộng cũng có thể kích hoạt cảnh báo.

## Cách chạy trên bo mạch

1. Dùng bo Digilent Arty A7-35T, camera OV7670, Pmod VGA và màn hình VGA. Đối chiếu dây nối với Phụ lục A của [báo cáo](report/BAOCAO_TTCS2_OV7670_Motion_Detection.pdf) và [tệp XDC](constrs/Arty-A7-35T-Live.xdc). Camera nhận nguồn từ bo và dùng các chân JA, JB, chipKIT. Pmod VGA nối với JC và JD.
2. Trong Vivado, mở **Hardware Manager → Open Target → Auto Connect**. Chọn **Program Device** và nạp [top.bit](bitstream/top.bit) cho FPGA trên bo Arty A7-35T.
3. Đặt `SW2 = SW3 = 0`. Bật `SW1` để hiển thị ảnh và `SW0` để cho phép vẽ viền và bật cảnh báo LD3.
4. Giữ camera cố định, đưa tay qua vùng quan sát rồi giữ yên. Quan sát màn hình và LD3 ở hai trạng thái. Khi bộ cấu hình ở trạng thái chờ, có thể nhấn `BTN0` để cấu hình lại camera.

## Mã nguồn và tệp nộp

| Thư mục | Nội dung |
|---|---|
| [rtl/](rtl/) | 11 tệp VHDL. Khối cấp cao nhất là [top.vhd](rtl/top.vhd). |
| [constrs/](constrs/) | Gán chân, chuẩn điện áp và ràng buộc thời gian. |
| [ip/](ip/) | Ba cấu hình IP cho hai bộ tạo xung và bộ nhớ ảnh hai cổng. |
| [sim/](sim/) | Sáu testbench dùng với Vivado XSim. |
| [scripts/](scripts/) | Tcl tạo dự án Vivado từ mã nguồn và IP. |
| [bitstream/](bitstream/) | Bitstream đã tạo cho Arty A7-35T. |
| [reports/](reports/) | Báo cáo sử dụng tài nguyên, định tuyến và định thời của Vivado. |
| [report/](report/) | Báo cáo học phần dạng PDF. |
| [images/](images/) và [video/](video/) | Ảnh mô hình và video thử nghiệm. |

## Tạo lại dự án và mô phỏng

Dự án gốc sử dụng **Vivado 2022.2**, linh kiện `xc7a35ticsg324-1L`. Sau khi tải và giải nén kho mã nguồn, mở Vivado khi chưa mở dự án nào. Trong **Tcl Console**, thay đường dẫn mẫu dưới đây bằng đường dẫn đến tệp [create_project.tcl](scripts/create_project.tcl) trên máy.

```tcl
source {D:/FPGA/OV7670-Motion-Detection/scripts/create_project.tcl}
```

Script tạo dự án trong thư mục `build/`. Các lần sau, mở `build/OV7670_Motion_Detection.xpr`. Để tạo bitstream mới, chọn **Run Synthesis → Run Implementation → Generate Bitstream** với khối cấp cao nhất là `top`.

Để mô phỏng, mở **Simulation Sources**, nhấp phải testbench muốn chạy, chọn **Set as Top → Run Behavioral Simulation**, sau đó nhập `run all` trong Tcl Console. Đọc các dòng `PASS` và kiểm tra lỗi assertion. Đóng phiên mô phỏng trước khi chuyển sang testbench khác.

| Testbench | Nội dung kiểm tra |
|---|---|
| [ov7670_config_integration_tb](sim/ov7670_config_integration_tb.vhd) | Thứ tự ghi 78 mục cấu hình, đọc lại dữ liệu từ mô hình cảm biến và kiểm tra xung `done`. |
| [ov7670_capture_tb_LIVE](sim/ov7670_capture_tb_LIVE.vhd) | Ghép màu RGB444, ghi 153.600 điểm ảnh trong hai khung và đưa địa chỉ về đầu khung. |
| [dual_port_bram_tb](sim/dual_port_bram_tb.vhd) | Ghi và đọc lại 76.800 từ màu qua hai cổng BRAM. |
| [ov7670_pclk_to_vga_tb_35T](sim/ov7670_pclk_to_vga_tb_35T.vhd) | Kiểm tra toàn bộ đường truyền từ camera qua bộ đệm đến VGA và tín hiệu cho phép xuất hình. |
| [motion_detect_tb](sim/motion_detect_tb.vhd) | Kiểm tra khung tham chiếu, khung thiếu và hai trường hợp sát ngưỡng. Với 95 mẫu, cờ bằng 0. Với 96 mẫu, cờ bằng 1. |
| [motion_overlay_tb](sim/motion_overlay_tb.vhd) | Kiểm tra tọa độ, độ dày viền đỏ, thời điểm cập nhật và xóa cảnh báo. |

## Kết quả triển khai

| Chỉ tiêu | Kết quả từ dự án gốc |
|---|---|
| [Tài nguyên sau khi đặt phần tử](reports/top_utilization_placed.rpt) | 694 LUT (3,34%), 663 thanh ghi (1,59%), 32,5 khối BRAM (65%), 0 DSP |
| [Trạng thái định tuyến](reports/top_route_status.rpt) | 1.521/1.521 kết nối cần định tuyến đã hoàn tất, 0 lỗi |
| [Định thời sau định tuyến](reports/top_timing_summary_routed.rpt) | WNS = +3,905 ns, WHS = +0,052 ns, WPWS = +3,000 ns |

Các giá trị định thời ứng với những đường đã được ràng buộc trong dự án. Chu kỳ PCLK 41,667 ns trong XDC được đặt theo giả định 24 MHz. Mục 3.6.2 của báo cáo trình bày phạm vi kiểm tra.

## Nguồn tham khảo

Thiết kế tham khảo dự án [OV7670_ArtyA7 của vogma](https://github.com/vogma/OV7670_ArtyA7) và bảng cấu hình trong [FPGA_OV7670_Camera_Interface của Angelo Jacobo](https://github.com/AngeloJacobo/FPGA_OV7670_Camera_Interface). Tệp [i2c_master.vhd](rtl/i2c_master.vhd) giữ phần ghi công và thông báo của Digi-Key. Các tài liệu kỹ thuật khác được liệt kê ở cuối báo cáo.
