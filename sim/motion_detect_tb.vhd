library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.finish;

entity motion_detect_tb is
end entity;

architecture sim of motion_detect_tb is
    signal clk, pclk : std_logic := '0';
    signal rst, vsync : std_logic := '1';
    signal camera_href, config_finished : std_logic := '0';
    signal camera_data : std_logic_vector(7 downto 0) := (others => '0');
    signal wea : std_logic_vector(0 downto 0);
    signal addra : std_logic_vector(16 downto 0);
    signal dina : std_logic_vector(11 downto 0);
    signal frame_done, motion_detected : std_logic;
    signal changed_pixels : unsigned(14 downto 0);
    signal results_seen : natural := 0;
    signal test_completed : boolean := false;
begin
    clk <= not clk after 5 ns when not test_completed else '0';
    pclk <= not pclk after 20 ns when not test_completed else '0';

    CAPTURE_DUT : entity work.ov7670_capture(rtl)
        port map (
            clk => clk,
            rst => rst,
            config_finished => config_finished,
            ov7670_vsync => vsync,
            ov7670_href => camera_href,
            ov7670_pclk => pclk,
            ov7670_data => camera_data,
            frame_finished_o => open,
            wea => wea,
            dina => dina,
            addra => addra
        );

    MOTION_DUT : entity work.motion_detect(rtl)
        port map (
            pclk => pclk,
            rst => rst,
            vsync => vsync,
            pixel_valid => wea(0),
            pixel_addr => addra,
            pixel_rgb => dina,
            frame_done => frame_done,
            changed_pixels => changed_pixels,
            motion_detected => motion_detected
        );

    process(pclk)
    begin
        if rising_edge(pclk) and frame_done = '1' then
            results_seen <= results_seen + 1;
        end if;
    end process;

    STIMULUS : process
        procedure wait_pclk(constant cycles : positive) is
        begin
            for i in 1 to cycles loop
                wait until rising_edge(pclk);
            end loop;
            wait for 1 ns;
        end procedure;

        procedure start_frame is
        begin
            vsync <= '1';
            wait_pclk(5);
            vsync <= '0';
            wait_pclk(5);
        end procedure;

        procedure send_pixel(constant rgb : std_logic_vector(11 downto 0)) is
        begin
            wait until falling_edge(pclk);
            camera_data <= "0000" & rgb(11 downto 8);
            wait until falling_edge(pclk);
            camera_data <= rgb(7 downto 0);
            wait_pclk(1);
        end procedure;

        procedure check_frame(
            constant description   : string;
            constant patch_samples : natural;
            constant patch_rgb     : std_logic_vector(11 downto 0);
            constant background    : std_logic_vector(11 downto 0);
            constant expected      : natural;
            constant motion        : std_logic
        ) is
            variable results_before : natural;
        begin
            results_before := results_seen;
            start_frame;
            for y in 0 to 239 loop
                camera_href <= '1';
                for x in 0 to 319 loop
                    if x < 20 and y < 20 and (y / 2) * 10 + x / 2 < patch_samples then
                        send_pixel(patch_rgb);
                    else
                        send_pixel(background);
                    end if;
                end loop;
                camera_href <= '0';
                wait_pclk(5);
            end loop;

            assert results_seen = results_before + 1
                report description & ": expected exactly one frame result" severity failure;
            assert changed_pixels = to_unsigned(expected, changed_pixels'length)
                report description & ": expected " & natural'image(expected) &
                       " changed pixels, got " & natural'image(to_integer(changed_pixels)) severity failure;
            assert motion_detected = motion
                report description & ": wrong motion_detected value" severity failure;
            report "PASS: " & description & ", changed_pixels=" & natural'image(expected) &
                   ", motion=" & std_logic'image(motion) severity note;
        end procedure;

        variable results_before : natural;
    begin
        wait_pclk(10);
        rst <= '0';
        wait_pclk(10);
        config_finished <= '1';
        wait_pclk(10);

        check_frame("first frame primes reference", 0, x"000", x"000", 0, '0');
        check_frame("identical frames", 0, x"000", x"000", 0, '0');
        check_frame("moving 10x10 patch on sampled grid", 100, x"222", x"000", 100, '1');
        check_frame("same patch stays still", 100, x"222", x"000", 0, '0');

        results_before := results_seen;
        start_frame;
        camera_href <= '1';
        for x in 0 to 39 loop
            send_pixel(x"FFF");
        end loop;
        camera_href <= '0';
        wait_pclk(6);
        assert results_seen = results_before and motion_detected = '0'
            report "partial frame emitted a false result" severity failure;
        report "PASS: partial frame produces no result" severity note;

        check_frame("first full frame after partial frame re-primes reference", 0, x"000", x"000", 0, '0');
        check_frame("95 changed pixels below frame threshold", 95, x"222", x"000", 95, '0');
        check_frame("darkening also counts", 0, x"000", x"000", 95, '0');
        check_frame("96 changed pixels at frame threshold", 96, x"222", x"000", 96, '1');
        check_frame("differences below pixel threshold", 96, x"333", x"111", 0, '0');
        check_frame("all samples change", 0, x"FFF", x"FFF", 19200, '1');

        report "PASS: OV7670 capture to motion detection" severity note;
        test_completed <= true;
        wait for 0 ns;
        finish;
        wait;
    end process;

    WATCHDOG : process
    begin
        wait until test_completed for 80 ms;
        assert test_completed report "motion_detect_tb timed out" severity failure;
        wait;
    end process;
end architecture;
