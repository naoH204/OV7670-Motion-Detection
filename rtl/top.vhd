LIBRARY ieee;
LIBRARY unisim;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE unisim.vcomponents.ALL;

-- OV7670 Live Video and motion detection for Arty A7-35T.
-- BTN0 reconfigures the camera; SW1 enables live VGA video.
-- SW0 enables the red motion indicator on RGB LD3.
-- SW2/SW3 select the diagnostic page on LD6 and LD7.
-- SCCB register readback is checked instead of relying on I2C ACK semantics.
ENTITY top IS
    PORT (
        clk              : IN    STD_LOGIC;
        uart_txd_in      : IN    STD_LOGIC;
        scl              : INOUT STD_LOGIC;
        sda              : INOUT STD_LOGIC;
        ov7670_vsync     : IN    STD_LOGIC;
        ov7670_href      : IN    STD_LOGIC;
        ov7670_pclk      : IN    STD_LOGIC;
        ov7670_xclk      : OUT   STD_LOGIC;
        ov7670_data      : IN    STD_LOGIC_VECTOR(7 DOWNTO 0);
        uart_rxd_out     : OUT   STD_LOGIC;
        btn              : IN    STD_LOGIC_VECTOR(3 DOWNTO 0);
        sw               : IN    STD_LOGIC_VECTOR(3 DOWNTO 0);
        led              : OUT   STD_LOGIC_VECTOR(3 DOWNTO 0);
        led3_r           : OUT   STD_LOGIC;
        ov7670_pwdn      : OUT   STD_LOGIC;
        ov7670_reset     : OUT   STD_LOGIC;
        VGA_HS_O         : OUT   STD_LOGIC;
        VGA_VS_O         : OUT   STD_LOGIC;
        VGA_R            : OUT   STD_LOGIC_VECTOR(3 DOWNTO 0);
        VGA_B            : OUT   STD_LOGIC_VECTOR(3 DOWNTO 0);
        VGA_G            : OUT   STD_LOGIC_VECTOR(3 DOWNTO 0)
    );
END top;

ARCHITECTURE rtl OF top IS
    -- Synchronous, per-domain reset release. MMCM LOCKED inputs are
    -- synchronized individually before combining to avoid a LUT driving
    -- asynchronous reset pins (Vivado LUTAR-1 and BRAM REQP-1839).
    SIGNAL rst          : STD_LOGIC := '1';
    SIGNAL rst_vga      : STD_LOGIC := '1';
    SIGNAL xlock_sys_meta, xlock_sys_sync : STD_LOGIC := '0';
    SIGNAL vlock_sys_meta, vlock_sys_sync : STD_LOGIC := '0';
    SIGNAL xlock_vga_meta, xlock_vga_sync : STD_LOGIC := '0';
    SIGNAL vlock_vga_meta, vlock_vga_sync : STD_LOGIC := '0';
    SIGNAL xclk_locked  : STD_LOGIC := '0';
    SIGNAL vga_locked   : STD_LOGIC := '0';
    SIGNAL clocks_ready : STD_LOGIC := '0';

    SIGNAL pxl_clk      : STD_LOGIC := '0';
    SIGNAL cam_pclk_buf : STD_LOGIC;
    SIGNAL xclk_ov7670  : STD_LOGIC := '0';

    COMPONENT clk_generator IS
        PORT (
            reset           : IN  STD_LOGIC;
            clk_in1         : IN  STD_LOGIC;
            locked          : OUT STD_LOGIC;
            o_xclk_ov7670   : OUT STD_LOGIC
        );
    END COMPONENT;

    COMPONENT vga_clk_gen IS
        PORT (
            clk_in1    : IN  STD_LOGIC;
            reset      : IN  STD_LOGIC;
            clk_out1   : OUT STD_LOGIC;
            locked     : OUT STD_LOGIC
        );
    END COMPONENT;

    COMPONENT blk_mem_gen_1 IS
        PORT (
            clka  : IN  STD_LOGIC;
            ena   : IN  STD_LOGIC;
            wea   : IN  STD_LOGIC_VECTOR(0 DOWNTO 0);
            addra : IN  STD_LOGIC_VECTOR(16 DOWNTO 0);
            dina  : IN  STD_LOGIC_VECTOR(11 DOWNTO 0);
            clkb  : IN  STD_LOGIC;
            enb   : IN  STD_LOGIC;
            addrb : IN  STD_LOGIC_VECTOR(16 DOWNTO 0);
            doutb : OUT STD_LOGIC_VECTOR(11 DOWNTO 0)
        );
    END COMPONENT;

    SIGNAL edge             : STD_LOGIC_VECTOR(3 DOWNTO 0) := (OTHERS => '0');
    SIGNAL config_finished  : STD_LOGIC := '0';
    SIGNAL readback_index   : INTEGER RANGE 0 TO 78 := 0;
    SIGNAL readback_prev    : STD_LOGIC := '0';
    SIGNAL readback_match   : STD_LOGIC_VECTOR(2 DOWNTO 0) := (OTHERS => '0');
    SIGNAL readback_all_ok  : STD_LOGIC := '0';
    SIGNAL uart_start       : STD_LOGIC := '0';
    SIGNAL uart_serial      : STD_LOGIC := '0';
    SIGNAL uart_byte_tx     : STD_LOGIC_VECTOR(7 DOWNTO 0) := (OTHERS => '0');
    SIGNAL frame_finished   : STD_LOGIC := '0';
    SIGNAL frame_seen       : STD_LOGIC := '0';
    SIGNAL motion_pclk      : STD_LOGIC;
    SIGNAL motion_meta, motion_sync : STD_LOGIC := '0';
    SIGNAL led_pwm_count   : UNSIGNED(15 DOWNTO 0) := (OTHERS => '0');
    SIGNAL box_x_min, box_x_max : UNSIGNED(7 DOWNTO 0);
    SIGNAL box_y_min, box_y_max : UNSIGNED(6 DOWNTO 0);
    SIGNAL box_camera, box_vga : STD_LOGIC_VECTOR(30 DOWNTO 0);
    SIGNAL overlay_enable : STD_LOGIC;

    SIGNAL wea              : STD_LOGIC_VECTOR(0 DOWNTO 0) := (OTHERS => '0');
    SIGNAL addra            : STD_LOGIC_VECTOR(16 DOWNTO 0) := (OTHERS => '0');
    SIGNAL dina             : STD_LOGIC_VECTOR(11 DOWNTO 0) := (OTHERS => '0');
    SIGNAL addrb            : STD_LOGIC_VECTOR(16 DOWNTO 0) := (OTHERS => '0');
    SIGNAL doutb            : STD_LOGIC_VECTOR(11 DOWNTO 0) := (OTHERS => '0');

    SIGNAL pclk_meta, pclk_sync, pclk_prev : STD_LOGIC := '0';
    SIGNAL vsync_meta, vsync_sync, vsync_prev : STD_LOGIC := '0';
    SIGNAL vsync_seen      : STD_LOGIC := '0';
    SIGNAL pclk_hold       : INTEGER RANGE 0 TO 10000000 := 0; -- ~100 ms at 100 MHz

    -- Extra synchronous-domain diagnostic observations only; no impact on
    -- Capture, BRAM or VGA functional paths.
    SIGNAL href_meta, href_sync : STD_LOGIC := '0';
    SIGNAL wr_meta, wr_sync     : STD_LOGIC := '0';
    SIGNAL wr_seen_pclk         : STD_LOGIC := '0'; -- sticky source-domain status
    SIGNAL high_meta, high_sync : STD_LOGIC := '0';
    SIGNAL href_seen, wr_seen   : STD_LOGIC := '0';
    SIGNAL high_seen, btn3_seen : STD_LOGIC := '0';

    SIGNAL sw1_meta, sw1_sync : STD_LOGIC := '0';
    SIGNAL sw0_vga_meta, sw0_vga_sync : STD_LOGIC := '0';

    ATTRIBUTE ASYNC_REG : STRING;
    ATTRIBUTE ASYNC_REG OF xlock_sys_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF xlock_sys_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF vlock_sys_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF vlock_sys_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF xlock_vga_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF xlock_vga_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF vlock_vga_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF vlock_vga_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF pclk_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF pclk_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF vsync_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF vsync_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF href_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF href_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF wr_meta   : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF wr_sync   : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF high_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF high_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF motion_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF motion_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF sw1_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF sw1_sync : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF sw0_vga_meta : SIGNAL IS "TRUE";
    ATTRIBUTE ASYNC_REG OF sw0_vga_sync : SIGNAL IS "TRUE";
BEGIN
    clocks_ready <= xclk_locked AND vga_locked;

    cam_pclk_global : BUFG
        PORT MAP (
            I => ov7670_pclk,
            O => cam_pclk_buf
        );

    -- Each MMCM LOCKED output is brought through 2 FFs before the AND.
    -- Reset is asserted/released *synchronously* in each local domain.
    -- Initial values keep both domains in reset during FPGA configuration.
    PROCESS(clk)
    BEGIN
        IF rising_edge(clk) THEN
            xlock_sys_meta <= xclk_locked;
            xlock_sys_sync <= xlock_sys_meta;
            vlock_sys_meta <= vga_locked;
            vlock_sys_sync <= vlock_sys_meta;
            rst <= NOT (xlock_sys_sync AND vlock_sys_sync);
        END IF;
    END PROCESS;

    PROCESS(pxl_clk)
    BEGIN
        IF rising_edge(pxl_clk) THEN
            xlock_vga_meta <= xclk_locked;
            xlock_vga_sync <= xlock_vga_meta;
            vlock_vga_meta <= vga_locked;
            vlock_vga_sync <= vlock_vga_meta;
            rst_vga <= NOT (xlock_vga_sync AND vlock_vga_sync);
        END IF;
    END PROCESS;

    xclk_pll : clk_generator
        PORT MAP (
            clk_in1 => clk,
            o_xclk_ov7670 => xclk_ov7670,
            reset => '0',
            locked => xclk_locked
        );

    vga_pll : vga_clk_gen
        PORT MAP (
            clk_in1 => clk,
            reset => '0',
            clk_out1 => pxl_clk,
            locked => vga_locked
        );

    ov7670_xclk <= xclk_ov7670;
    ov7670_pwdn <= '0';

    ov7670_configuration : ENTITY work.ov7670_configuration(Behavioral)
        PORT MAP (
            clk => clk,
            rst => rst,
            sda => sda,
            scl => scl,
            ov7670_reset => ov7670_reset,
            start => edge(0),
            ack_err => OPEN,
            done => uart_start,
            config_finished => config_finished,
            reg_value => uart_byte_tx
        );

    frame_buffer : blk_mem_gen_1
        PORT MAP (
            clka => cam_pclk_buf,
            ena => '1',
            wea => wea,
            addra => addra,
            dina => dina,
            clkb => pxl_clk,
            enb => '1',
            addrb => addrb,
            doutb => doutb
        );

    ov7670_capture : ENTITY work.ov7670_capture(rtl)
        PORT MAP (
            clk => clk,
            rst => rst,
            config_finished => config_finished,
            ov7670_pclk => cam_pclk_buf,
            ov7670_vsync => ov7670_vsync,
            ov7670_href => ov7670_href,
            ov7670_data => ov7670_data,
            frame_finished_o => frame_finished,
            wea => wea,
            dina => dina,
            addra => addra
        );

    motion_detector : ENTITY work.motion_detect(rtl)
        PORT MAP (
            pclk => cam_pclk_buf,
            rst => rst,
            vsync => ov7670_vsync,
            pixel_valid => wea(0),
            pixel_addr => addra,
            pixel_rgb => dina,
            frame_done => OPEN,
            changed_pixels => OPEN,
            motion_detected => motion_pclk,
            box_x_min => box_x_min,
            box_x_max => box_x_max,
            box_y_min => box_y_min,
            box_y_max => box_y_max
        );

    box_camera <= motion_pclk & STD_LOGIC_VECTOR(box_x_min) & STD_LOGIC_VECTOR(box_x_max) &
                  STD_LOGIC_VECTOR(box_y_min) & STD_LOGIC_VECTOR(box_y_max);
    overlay_enable <= box_vga(30) AND sw0_vga_sync;

    motion_box_transfer : ENTITY work.motion_box_cdc(rtl)
        PORT MAP (
            src_clk => cam_pclk_buf,
            src_rst => rst,
            src_data => box_camera,
            dst_clk => pxl_clk,
            dst_rst => rst_vga,
            dst_data => box_vga
        );

    EDGE_DETECT : ENTITY work.debounce(Behavioral)
        PORT MAP (
            clk => clk,
            btn => btn,
            edge => edge
        );

    UART_TX : ENTITY work.uart_tx_own(rtl)
        PORT MAP (
            clk => clk,
            rst => rst,
            i_start => uart_start,
            i_byte => uart_byte_tx,
            o_serial => uart_serial,
            o_done => OPEN
        );

    -- Synchronize the video and alarm switches to the VGA clock domain.
    PROCESS(pxl_clk)
    BEGIN
        IF rising_edge(pxl_clk) THEN
            IF rst_vga = '1' THEN
                sw1_meta <= '0';
                sw1_sync <= '0';
                sw0_vga_meta <= '0';
                sw0_vga_sync <= '0';
            ELSE
                sw1_meta <= sw(1);
                sw1_sync <= sw1_meta;
                sw0_vga_meta <= sw(0);
                sw0_vga_sync <= sw0_vga_meta;
            END IF;
        END IF;
    END PROCESS;

    vga_controller : ENTITY work.vga_controller(rtl)
        PORT MAP (
            pxl_clk => pxl_clk,
            rst => rst_vga,
            video_enable => sw1_sync,
            VGA_HS_O => VGA_HS_O,
            VGA_VS_O => VGA_VS_O,
            VGA_R => VGA_R,
            VGA_G => VGA_G,
            VGA_B => VGA_B,
            addrb => addrb,
            doutb => doutb,
            box_valid => overlay_enable,
            box_x_min => UNSIGNED(box_vga(29 DOWNTO 22)),
            box_x_max => UNSIGNED(box_vga(21 DOWNTO 14)),
            box_y_min => UNSIGNED(box_vga(13 DOWNTO 7)),
            box_y_max => UNSIGNED(box_vga(6 DOWNTO 0))
        );

    -- A sticky BRAM-write observation registered in the CAMERA PCLK domain.
    -- Do not pass combinational WEA across CDC (previous CDC-10 Critical).
    -- Sticky until FPGA reconfiguration; there is deliberately no async reset
    -- on a BRAM-facing write-control path.
    PROCESS(cam_pclk_buf)
    BEGIN
        IF rising_edge(cam_pclk_buf) THEN
            IF wea(0) = '1' THEN
                wr_seen_pclk <= '1';
            END IF;
        END IF;
    END PROCESS;

    -- Diagnostic LEDs. In SW3=1 mode, display alternate diagnostics.
    PROCESS(clk)
    BEGIN
        IF rising_edge(clk) THEN
            IF rst = '1' THEN
                pclk_meta <= '0';
                pclk_sync <= '0';
                pclk_prev <= '0';
                vsync_meta <= '0';
                vsync_sync <= '0';
                vsync_prev <= '0';
                pclk_hold <= 0;
                vsync_seen <= '0';
                readback_index <= 0;
                readback_prev <= '0';
                readback_match <= (OTHERS => '0');
                frame_seen <= '0';
                href_meta <= '0';
                href_sync <= '0';
                wr_meta <= '0';
                wr_sync <= '0';
                high_meta <= '0';
                high_sync <= '0';
                href_seen <= '0';
                wr_seen <= '0';
                high_seen <= '0';
                btn3_seen <= '0';
                motion_meta <= '0';
                motion_sync <= '0';
                led_pwm_count <= (OTHERS => '0');
            ELSE
                motion_meta <= motion_pclk;
                motion_sync <= motion_meta;
                IF motion_sync = '1' THEN
                    led_pwm_count <= led_pwm_count + 1;
                ELSE
                    led_pwm_count <= (OTHERS => '0');
                END IF;
                pclk_meta <= ov7670_pclk;
                pclk_sync <= pclk_meta;
                pclk_prev <= pclk_sync;
                href_meta <= ov7670_href;
                href_sync <= href_meta;
                wr_meta <= wr_seen_pclk;
                wr_sync <= wr_meta;
                high_meta <= addra(16);
                high_sync <= high_meta;
                vsync_meta <= ov7670_vsync;
                vsync_sync <= vsync_meta;
                vsync_prev <= vsync_sync;

                IF pclk_sync = '1' AND pclk_prev = '0' THEN
                    pclk_hold <= 10000000;
                ELSIF pclk_hold > 0 THEN
                    pclk_hold <= pclk_hold - 1;
                END IF;

                IF vsync_sync = '1' AND vsync_prev = '0' THEN
                    vsync_seen <= '1';
                END IF;
                -- SCCB readback check, sampled once per completed register read.
                -- ROM slots 1, 2, 3 are COM10, COM15, RGB444.
                -- The 9th SCCB bit can be Don't-Care: raw ACK is not reliable.
                readback_prev <= uart_start;
                IF edge(0) = '1' THEN
                    readback_index <= 0;
                    readback_match <= (OTHERS => '0');
                ELSIF uart_start = '1' AND readback_prev = '0' THEN
                    CASE readback_index IS
                        WHEN 1 =>
                            IF uart_byte_tx = x"00" THEN
                                readback_match(0) <= '1';
                            END IF;
                        WHEN 2 =>
                            IF uart_byte_tx = x"D0" THEN
                                readback_match(1) <= '1';
                            END IF;
                        WHEN 3 =>
                            IF uart_byte_tx = x"02" THEN
                                readback_match(2) <= '1';
                            END IF;
                        WHEN OTHERS => NULL;
                    END CASE;
                    IF readback_index < 78 THEN
                        readback_index <= readback_index + 1;
                    END IF;
                END IF;
                IF frame_finished = '1' THEN
                    frame_seen <= '1';
                END IF;
                IF edge(3) = '1' THEN
                    btn3_seen <= '1';
                END IF;
                IF href_sync = '1' THEN
                    href_seen <= '1';
                END IF;
                IF wr_sync = '1' THEN
                    wr_seen <= '1';
                END IF;
                IF high_sync = '1' THEN
                    high_seen <= '1';
                END IF;
            END IF;
        END IF;
    END PROCESS;

    readback_all_ok <= '1' WHEN readback_match = "111" ELSE '0';

    led(0) <= clocks_ready;                                -- LD4: PLL locked
    led(1) <= '1' WHEN pclk_hold > 0 ELSE '0';            -- LD5: PCLK detected
    -- Keep the RGB LED at 50% duty cycle while the motion indicator is active.
    led3_r <= motion_sync AND sw(0) AND NOT led_pwm_count(15);
    -- Four debug display pages selected by SW2/SW3. They do not affect Capture.
    -- SW2=0, SW3=0: LD6=config_finished  LD7=frame_finished
    -- SW2=0, SW3=1: LD6=3 readbacks MATCH LD7=VSYNC seen
    -- SW2=1, SW3=0: LD6=BTN3 event seen  LD7=HREF seen
    -- SW2=1, SW3=1: LD6=BRAM WEA seen    LD7=BRAM address bit16 seen
    PROCESS(sw, config_finished, frame_seen, readback_all_ok, vsync_seen,
            btn3_seen, href_seen, wr_seen, high_seen)
    BEGIN
        led(2) <= '0';
        led(3) <= '0';
        IF sw(2) = '0' THEN
            IF sw(3) = '0' THEN
                led(2) <= config_finished;
                led(3) <= frame_seen;
            ELSE
                led(2) <= readback_all_ok;
                led(3) <= vsync_seen;
            END IF;
        ELSE
            IF sw(3) = '0' THEN
                led(2) <= btn3_seen;
                led(3) <= href_seen;
            ELSE
                led(2) <= wr_seen;
                led(3) <= high_seen;
            END IF;
        END IF;
    END PROCESS;

    uart_rxd_out <= uart_serial;
END rtl;
