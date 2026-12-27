library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity motion_overlay_tb is
end entity;

architecture sim of motion_overlay_tb is
    constant C_WIDTH : natural := 320;
    constant C_HEIGHT : natural := 240;
    constant C_BACKGROUND : std_logic_vector(11 downto 0) := x"246";
    constant C_RED : std_logic_vector(11 downto 0) := x"F00";
    signal pclk, pxl_clk : std_logic := '0';
    signal rst : std_logic := '1';
    signal cam_vsync, pixel_valid : std_logic := '0';
    signal pixel_addr : std_logic_vector(16 downto 0) := (others => '0');
    signal pixel_rgb, vga_rgb : std_logic_vector(11 downto 0) := (others => '0');
    signal cam_frame_done, motion : std_logic;
    signal changed_pixels : unsigned(14 downto 0);
    signal x_min, x_max : unsigned(7 downto 0);
    signal y_min, y_max : unsigned(6 downto 0);
    signal box_camera, box_vga : std_logic_vector(30 downto 0);
    signal scan_x, scan_y, vga_frame : natural := 0;
    signal test_complete : boolean := false;
begin
    pclk <= not pclk after 5 ns when not test_complete else '0';
    pxl_clk <= not pxl_clk after 7 ns when not test_complete else '0';

    detector : entity work.motion_detect(rtl)
        port map (
            pclk => pclk, rst => rst, vsync => cam_vsync,
            pixel_valid => pixel_valid, pixel_addr => pixel_addr, pixel_rgb => pixel_rgb,
            frame_done => cam_frame_done, changed_pixels => changed_pixels,
            motion_detected => motion, box_x_min => x_min, box_x_max => x_max,
            box_y_min => y_min, box_y_max => y_max
        );

    box_camera <= motion & std_logic_vector(x_min) & std_logic_vector(x_max) &
                  std_logic_vector(y_min) & std_logic_vector(y_max);

    transfer : entity work.motion_box_cdc(rtl)
        port map (
            src_clk => pclk, src_rst => rst, src_data => box_camera,
            dst_clk => pxl_clk, dst_rst => rst, dst_data => box_vga
        );

    display : entity work.vga_controller(rtl)
        port map (
            pxl_clk => pxl_clk, rst => rst, video_enable => '1',
            VGA_HS_O => open, VGA_VS_O => open, addrb => open,
            VGA_R => vga_rgb(11 downto 8), VGA_G => vga_rgb(7 downto 4),
            VGA_B => vga_rgb(3 downto 0), doutb => C_BACKGROUND,
            box_valid => box_vga(30), box_x_min => unsigned(box_vga(29 downto 22)),
            box_x_max => unsigned(box_vga(21 downto 14)),
            box_y_min => unsigned(box_vga(13 downto 7)),
            box_y_max => unsigned(box_vga(6 downto 0))
        );

    raster_check : process
        variable expected_rgb : std_logic_vector(11 downto 0);
    begin
        wait until rising_edge(pxl_clk);
        if rst = '0' then
            if scan_x = 799 then
                scan_x <= 0;
                if scan_y = 524 then
                    scan_y <= 0;
                    vga_frame <= vga_frame + 1;
                else
                    scan_y <= scan_y + 1;
                end if;
            else
                scan_x <= scan_x + 1;
            end if;
            wait for 1 ns;
            expected_rgb := C_BACKGROUND;
            if scan_x >= 640 or scan_y >= 480 then
                expected_rgb := x"000";
            elsif vga_frame = 1 and scan_x >= 200 and scan_x <= 239 and
                  scan_y >= 120 and scan_y <= 159 then
                if scan_x <= 201 or scan_x >= 238 or scan_y <= 121 or scan_y >= 158 then
                    expected_rgb := C_RED;
                end if;
            end if;
            assert vga_rgb = expected_rgb
                report "Unexpected VGA color in frame " & natural'image(vga_frame) &
                       " at (" & natural'image(scan_x) & "," & natural'image(scan_y) & ")"
                severity failure;
        end if;
    end process;

    stimulus : process
        procedure send_frame(with_patch : boolean) is
        begin
            wait until falling_edge(pclk);
            cam_vsync <= '1';
            for blank_tick in 1 to 4 loop
                wait until falling_edge(pclk);
            end loop;
            cam_vsync <= '0';
            pixel_valid <= '1';
            for y in 0 to C_HEIGHT - 1 loop
                for x in 0 to C_WIDTH - 1 loop
                    pixel_addr <= std_logic_vector(to_unsigned(y * C_WIDTH + x, pixel_addr'length));
                    if with_patch and x >= 100 and x <= 119 and y >= 60 and y <= 79 then
                        pixel_rgb <= x"FFF";
                    else
                        pixel_rgb <= x"111";
                    end if;
                    wait until falling_edge(pclk);
                end loop;
            end loop;
            pixel_valid <= '0';
            assert cam_frame_done = '1' report "Missing camera frame completion" severity failure;
        end procedure;
    begin
        wait for 100 ns;
        wait until falling_edge(pxl_clk);
        rst <= '0';

        send_frame(false);
        assert motion = '0' report "The reference frame raised an alarm" severity failure;
        send_frame(true);
        assert motion = '1' and changed_pixels = 100
            report "Expected 100 changed samples and motion" severity failure;
        assert x_min = 50 and x_max = 59 and y_min = 30 and y_max = 39
            report "Wrong motion bounds" severity failure;

        wait until vga_frame = 1 and scan_y = 20;
        send_frame(true);
        assert motion = '0' and changed_pixels = 0
            report "The stationary camera frame still raised an alarm" severity failure;

        wait until vga_frame = 2 and scan_y = 160;
        test_complete <= true;
        report "PASS: motion bounds, 2-pixel red VGA border, frame updates, and alarm clear"
            severity note;
        finish;
        wait;
    end process;

    watchdog : process
    begin
        wait until test_complete for 25 ms;
        assert test_complete report "Motion overlay test timed out" severity failure;
        wait;
    end process;
end architecture;
