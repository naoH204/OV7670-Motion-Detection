-- Automatic QVGA capture -> blk_mem_gen_1 -> VGA 2x.
-- Vivado 2022.2, VHDL-2008. In Vivado, bind the project's blk_mem_gen_1 IP.
-- Port A writes on the continuous camera PCLK; port B reads on the VGA clock.
-- The stimulus supplies config_finished; SCCB has a separate integration test.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity ov7670_pclk_to_vga_tb_35T is
end entity;

architecture sim of ov7670_pclk_to_vga_tb_35T is
    constant IMG_W        : natural := 320;
    constant IMG_H        : natural := 240;
    constant N_PIXELS     : natural := IMG_W * IMG_H;
    constant VGA_W        : natural := 640;
    constant VGA_H        : natural := 480;
    constant H_TOTAL      : natural := 800;
    constant V_TOTAL      : natural := 525;
    constant FRAME_TICKS  : natural := H_TOTAL * V_TOTAL;
    constant SYS_PERIOD   : time := 10 ns;
    constant PIX_PERIOD   : time := 39722 ps; -- approximately 25.175 MHz
    constant PCLK_HALF    : time := 20 ns;   -- camera stimulus = 25 MHz during active video

    signal clk100         : std_logic := '0';
    signal pxl_clk        : std_logic := '0';
    signal rst            : std_logic := '1';
    signal config_finished : std_logic := '0';
    signal video_enable   : std_logic := '0';
    signal ov7670_vsync   : std_logic := '1';
    signal ov7670_href    : std_logic := '0';
    signal ov7670_pclk    : std_logic := '0';
    signal ov7670_data    : std_logic_vector(7 downto 0) := (others => '0');
    signal frame_finished : std_logic;

    signal wea            : std_logic_vector(0 downto 0);
    signal addra          : std_logic_vector(16 downto 0);
    signal dina           : std_logic_vector(11 downto 0);
    signal addrb          : std_logic_vector(16 downto 0);
    signal doutb          : std_logic_vector(11 downto 0);
    signal enb            : std_logic := '0';
    signal hs             : std_logic;
    signal vs             : std_logic;
    signal red            : std_logic_vector(3 downto 0);
    signal green          : std_logic_vector(3 downto 0);
    signal blue           : std_logic_vector(3 downto 0);
    signal writes         : natural range 0 to N_PIXELS + 1 := 0;
    signal frame_pulses   : natural range 0 to 2 := 0;
    signal capture_ready  : std_logic := '0';
    signal target_frame   : std_logic := '0';

    function source_pixel(index : natural) return std_logic_vector is
    begin
        -- Use precisely the same varying two-byte camera stimulus as the
        -- previously passing ov7670_capture_tb, making address shifts visible.
        return std_logic_vector(to_unsigned((16#1234# + 73 * index) mod 65536, 16));
    end function;

    procedure send_byte(
        signal pclk : in std_logic;
        signal data : out std_logic_vector(7 downto 0);
        constant byte_value : in std_logic_vector(7 downto 0)
    ) is
    begin
        wait until falling_edge(pclk);
        data <= byte_value;
        wait until rising_edge(pclk);
        wait for 1 ns;
    end procedure;

    component blk_mem_gen_1 is
        port (
            clka  : in std_logic;
            ena   : in std_logic;
            wea   : in std_logic_vector(0 downto 0);
            addra : in std_logic_vector(16 downto 0);
            dina  : in std_logic_vector(11 downto 0);
            clkb  : in std_logic;
            enb   : in std_logic;
            addrb : in std_logic_vector(16 downto 0);
            doutb : out std_logic_vector(11 downto 0)
        );
    end component;
begin
    clk100  <= not clk100 after SYS_PERIOD / 2;
    pxl_clk <= not pxl_clk after PIX_PERIOD / 2;
    ov7670_pclk <= not ov7670_pclk after PCLK_HALF;

    CAPTURE_DUT : entity work.ov7670_capture(rtl)
        port map (
            clk => clk100,
            rst => rst,
            config_finished => config_finished,
            ov7670_vsync => ov7670_vsync,
            ov7670_href => ov7670_href,
            ov7670_pclk => ov7670_pclk,
            ov7670_data => ov7670_data,
            frame_finished_o => frame_finished,
            wea => wea,
            dina => dina,
            addra => addra
        );

    -- Actual dual-clock IP, not a permissive combinational RAM mock.
    FRAME_BUFFER_DUT : blk_mem_gen_1
        port map (
            clka => ov7670_pclk,
            ena => '1',
            wea => wea,
            addra => addra,
            dina => dina,
            clkb => pxl_clk,
            enb => enb,
            addrb => addrb,
            doutb => doutb
        );

    VGA_DUT : entity work.vga_controller(rtl)
        port map (
            pxl_clk => pxl_clk,
            rst => rst,
            video_enable => video_enable,
            VGA_HS_O => hs,
            VGA_VS_O => vs,
            VGA_R => red,
            VGA_G => green,
            VGA_B => blue,
            addrb => addrb,
            doutb => doutb
        );

    -- Check the write address AND data before RAM clocks them into port A.
    WRITE_MONITOR : process(ov7670_pclk)
        variable got_address : natural;
        variable expected16 : std_logic_vector(15 downto 0);
    begin
        if rising_edge(ov7670_pclk) then
            if rst = '0' then
                if wea(0) = '1' then
                    assert target_frame = '1'
                        report "CAPTURE->BRAM FAIL: unexpected write in dummy frame"
                        severity failure;
                    assert writes < N_PIXELS
                        report "CAPTURE->BRAM FAIL: too many writes" severity failure;
                    got_address := to_integer(unsigned(addra));
                    assert got_address = writes
                        report "CAPTURE->BRAM FAIL: address expected=" & integer'image(writes) &
                               " got=" & integer'image(got_address) severity failure;
                    expected16 := source_pixel(writes);
                    assert dina = expected16(11 downto 0)
                        report "CAPTURE->BRAM FAIL: RGB444 data at pixel=" & integer'image(writes) &
                               " expected(dec)=" & integer'image(to_integer(unsigned(expected16(11 downto 0)))) &
                               " got(dec)=" & integer'image(to_integer(unsigned(dina))) severity failure;
                    writes <= writes + 1;
                end if;
            end if;
        end if;
    end process;

    -- FRAME_FINISHED is a one-cycle pulse in the 100 MHz clock domain.
    FRAME_MONITOR : process(clk100)
    begin
        if rising_edge(clk100) then
            if rst = '0' and frame_finished = '1' then
                assert frame_pulses = 0
                    report "CAPTURE FAIL: extra frame_finished pulse" severity failure;
                frame_pulses <= frame_pulses + 1;
                assert writes = N_PIXELS
                    report "CAPTURE FAIL: frame_finished before all BRAM writes"
                    severity failure;
            end if;
        end if;
    end process;

    CAMERA_STIMULUS : process
        variable word16 : std_logic_vector(15 downto 0);
    begin
        wait for 100 ns;
        rst <= '0';
        wait for 400 ns;

        -- Configuration completes during a partial frame. Wait for fresh VSYNC.
        ov7670_vsync <= '0';
        wait for 200 ns;
        ov7670_href <= '1';
        for i in 0 to 7 loop
            send_byte(ov7670_pclk, ov7670_data, x"AB");
        end loop;
        config_finished <= '1';
        wait for 10 ns;
        config_finished <= '0';
        wait for 300 ns;
        for i in 0 to 7 loop
            send_byte(ov7670_pclk, ov7670_data, x"CD");
        end loop;
        ov7670_href <= '0';
        wait for 200 ns;
        assert writes = 0
            report "CAPTURE FAIL: wrote into RAM from partial frame" severity failure;

        ov7670_vsync <= '1';
        wait for 240 ns;
        ov7670_vsync <= '0';
        target_frame <= '1';
        wait for 200 ns;
        for y in 0 to IMG_H - 1 loop
            ov7670_href <= '1';
            for x in 0 to IMG_W - 1 loop
                word16 := source_pixel(y * IMG_W + x);
                send_byte(ov7670_pclk, ov7670_data, word16(15 downto 8));
                send_byte(ov7670_pclk, ov7670_data, word16(7 downto 0));
            end loop;
            ov7670_href <= '0';
            wait for 200 ns;
        end loop;
        wait for 400 ns;
        assert writes = N_PIXELS
            report "CAPTURE->BRAM FAIL: missing writes, got=" & integer'image(writes)
            severity failure;
        assert frame_pulses = 1
            report "CAPTURE FAIL: frame_finished not asserted exactly once" severity failure;
        assert to_integer(unsigned(addra)) = N_PIXELS - 1
            report "CAPTURE FAIL: final BRAM address not 76799" severity failure;
        report "CAPTURE PASS: 76800 RGB444 writes, continuous PCLK" severity note;
        capture_ready <= '1';
        wait;
    end process;

    VGA_SCOREBOARD : process
        variable x, y            : natural := 0;
        variable visible_count  : natural := 0;
        variable hsync_low_count : natural := 0;
        variable vsync_low_count : natural := 0;

        procedure advance(variable col, row : inout natural) is
        begin
            if col = H_TOTAL - 1 then
                col := 0;
                row := (row + 1) mod V_TOTAL;
            else
                col := col + 1;
            end if;
        end procedure;

        procedure check_pixel is
            variable next_x, next_y : natural;
            variable expected_addr : natural := 0;
            variable expected_hs, expected_vs : std_logic := '1';
            variable expected_rgb : std_logic_vector(11 downto 0) := (others => '0');
            variable pixel : std_logic_vector(15 downto 0);
        begin
            wait until rising_edge(pxl_clk);
            advance(x, y);
            wait for 1 ns;

            if x >= 656 and x < 752 then
                expected_hs := '0';
                hsync_low_count := hsync_low_count + 1;
            end if;
            if y >= 490 and y < 492 then
                expected_vs := '0';
                vsync_low_count := vsync_low_count + 1;
            end if;
            assert hs = expected_hs and vs = expected_vs
                report "VGA SYNC FAIL at x=" & integer'image(x) & " y=" & integer'image(y)
                severity failure;

            next_x := x;
            next_y := y;
            advance(next_x, next_y);
            if next_x < VGA_W and next_y < VGA_H then
                expected_addr := (next_y / 2) * IMG_W + (next_x / 2);
            end if;
            assert to_integer(unsigned(addrb)) = expected_addr
                report "VGA BRAM address FAIL at x=" & integer'image(x) & " y=" & integer'image(y)
                severity failure;

            if x < VGA_W and y < VGA_H then
                visible_count := visible_count + 1;
                pixel := source_pixel((y / 2) * IMG_W + (x / 2));
                expected_rgb := pixel(11 downto 0);
            end if;
            assert (red & green & blue) = expected_rgb
                report "VGA RGB FAIL at x=" & integer'image(x) & " y=" & integer'image(y)
                severity failure;
        end procedure;
    begin
        wait until capture_ready = '1';
        -- Preload address zero before starting the scan.
        enb <= '1';
        for i in 1 to 3 loop
            wait until falling_edge(pxl_clk);
        end loop;
        video_enable <= '1';

        for tick in 1 to FRAME_TICKS loop
            check_pixel;
        end loop;
        report "LIVE VGA PASS: complete 640x480 RGB444 frame with 2x scaling" severity note;

        assert visible_count = VGA_W * VGA_H
            report "VGA FAIL: visible pixel count" severity failure;
        assert hsync_low_count = 96 * V_TOTAL and vsync_low_count = 2 * H_TOTAL
            report "VGA FAIL: sync pulse count" severity failure;
        assert writes = N_PIXELS and frame_pulses = 1
            report "CAPTURE FAIL: source frame changed during VGA scan" severity failure;
        wait until falling_edge(pxl_clk);
        video_enable <= '0';
        for tick in 1 to 4 loop
            wait until rising_edge(pxl_clk);
            wait for 1 ns;
            assert (red & green & blue) = x"000" and unsigned(addrb) = 0
                report "VGA FAIL: output not blank with video disabled" severity failure;
        end loop;
        wait until falling_edge(pxl_clk);
        video_enable <= '1';
        check_pixel;
        check_pixel;

        report "PASS: automatic capture, BRAM, VGA, and video enable" severity note;
        finish;
        wait;
    end process;

    WATCHDOG : process
    begin
        wait for 35 ms;
        assert false report "TIMEOUT FAIL: capture and VGA scan did not complete" severity failure;
        wait;
    end process;
end architecture;
