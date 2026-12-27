LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

ENTITY vga_controller IS
    PORT (
        pxl_clk      : IN  STD_LOGIC;
        rst          : IN  STD_LOGIC;
        video_enable : IN  STD_LOGIC;
        VGA_HS_O     : OUT STD_LOGIC;
        VGA_VS_O     : OUT STD_LOGIC;
        VGA_R        : OUT STD_LOGIC_VECTOR(3 DOWNTO 0);
        VGA_G        : OUT STD_LOGIC_VECTOR(3 DOWNTO 0);
        VGA_B        : OUT STD_LOGIC_VECTOR(3 DOWNTO 0);
        addrb        : OUT STD_LOGIC_VECTOR(16 DOWNTO 0);
        doutb        : IN  STD_LOGIC_VECTOR(11 DOWNTO 0);
        box_valid    : IN  STD_LOGIC := '0';
        box_x_min    : IN  UNSIGNED(7 DOWNTO 0) := (OTHERS => '0');
        box_x_max    : IN  UNSIGNED(7 DOWNTO 0) := (OTHERS => '0');
        box_y_min    : IN  UNSIGNED(6 DOWNTO 0) := (OTHERS => '0');
        box_y_max    : IN  UNSIGNED(6 DOWNTO 0) := (OTHERS => '0')
    );
END vga_controller;

ARCHITECTURE rtl OF vga_controller IS
    CONSTANT CAMERA_WIDTH : NATURAL := 320;
    CONSTANT H_VISIBLE    : NATURAL := 640;
    CONSTANT V_VISIBLE    : NATURAL := 480;
    CONSTANT H_SYNC_START : NATURAL := H_VISIBLE + 16;
    CONSTANT H_SYNC_END   : NATURAL := H_SYNC_START + 96;
    CONSTANT V_SYNC_START : NATURAL := V_VISIBLE + 10;
    CONSTANT V_SYNC_END   : NATURAL := V_SYNC_START + 2;
    CONSTANT H_TOTAL      : NATURAL := 800;
    CONSTANT V_TOTAL      : NATURAL := 525;

    SIGNAL h_count, next_h : NATURAL RANGE 0 TO H_TOTAL - 1 := 0;
    SIGNAL v_count, next_v : NATURAL RANGE 0 TO V_TOTAL - 1 := 0;
    SIGNAL pixel_rgb : STD_LOGIC_VECTOR(11 DOWNTO 0);
    SIGNAL active_valid : STD_LOGIC := '0';
    SIGNAL left_edge, right_edge : NATURAL RANGE 0 TO 1023 := 3;
    SIGNAL top_edge, bottom_edge : NATURAL RANGE 0 TO 511 := 3;
    SIGNAL on_border, visible : BOOLEAN;
BEGIN
    PROCESS(h_count, v_count, video_enable)
    BEGIN
        next_h <= h_count;
        next_v <= v_count;
        IF video_enable = '1' THEN
            IF h_count = H_TOTAL - 1 THEN
                next_h <= 0;
                IF v_count = V_TOTAL - 1 THEN
                    next_v <= 0;
                ELSE
                    next_v <= v_count + 1;
                END IF;
            ELSE
                next_h <= h_count + 1;
            END IF;
        END IF;
    END PROCESS;

    PROCESS(pxl_clk)
    BEGIN
        IF rising_edge(pxl_clk) THEN
            IF rst = '1' THEN
                h_count <= 0;
                v_count <= 0;
                active_valid <= '0';
            ELSE
                h_count <= next_h;
                v_count <= next_v;
                IF video_enable = '1' AND h_count = H_TOTAL - 1 AND v_count = V_TOTAL - 1 THEN
                    -- One motion sample covers 2x2 camera pixels and 4x4 VGA pixels.
                    active_valid <= box_valid;
                    left_edge <= 4 * to_integer(box_x_min);
                    right_edge <= 4 * to_integer(box_x_max) + 3;
                    top_edge <= 4 * to_integer(box_y_min);
                    bottom_edge <= 4 * to_integer(box_y_max) + 3;
                END IF;
            END IF;
        END IF;
    END PROCESS;

    VGA_HS_O <= '0' WHEN h_count >= H_SYNC_START AND h_count < H_SYNC_END ELSE '1';
    VGA_VS_O <= '0' WHEN v_count >= V_SYNC_START AND v_count < V_SYNC_END ELSE '1';

    -- One-clock BRAM read latency. Prefetch the next displayed pixel (2x scaling).
    addrb <= STD_LOGIC_VECTOR(to_unsigned((next_v / 2) * CAMERA_WIDTH + next_h / 2, addrb'length))
        WHEN next_h < H_VISIBLE AND next_v < V_VISIBLE AND video_enable = '1'
        ELSE (OTHERS => '0');

    visible <= h_count < H_VISIBLE AND v_count < V_VISIBLE AND video_enable = '1';
    on_border <= active_valid = '1' AND
        h_count >= left_edge AND h_count <= right_edge AND
        v_count >= top_edge AND v_count <= bottom_edge AND
        (h_count < left_edge + 2 OR h_count > right_edge - 2 OR
         v_count < top_edge + 2 OR v_count > bottom_edge - 2);

    pixel_rgb <= x"F00" WHEN visible AND on_border ELSE
                 doutb WHEN visible ELSE
                 (OTHERS => '0');

    VGA_R <= pixel_rgb(11 DOWNTO 8);
    VGA_G <= pixel_rgb(7 DOWNTO 4);
    VGA_B <= pixel_rgb(3 DOWNTO 0);
END ARCHITECTURE;
