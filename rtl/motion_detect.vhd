library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity motion_detect is
    generic (
        G_DIFF_MIN   : positive range 1 to 60 := 8;
        G_MIN_PIXELS : positive range 1 to 19200 := 96
    );
    port (
        pclk             : in  std_logic;
        rst              : in  std_logic;
        vsync            : in  std_logic;
        pixel_valid      : in  std_logic;
        pixel_addr       : in  std_logic_vector(16 downto 0);
        pixel_rgb        : in  std_logic_vector(11 downto 0);
        frame_done       : out std_logic;
        changed_pixels   : out unsigned(14 downto 0);
        motion_detected  : out std_logic;
        box_x_min        : out unsigned(7 downto 0) := (others => '0');
        box_x_max        : out unsigned(7 downto 0) := (others => '0');
        box_y_min        : out unsigned(6 downto 0) := (others => '0');
        box_y_max        : out unsigned(6 downto 0) := (others => '0')
    );
end entity;

architecture rtl of motion_detect is
    constant C_WIDTH   : positive := 320;
    constant C_HEIGHT  : positive := 240;
    constant C_PIXELS  : positive := C_WIDTH * C_HEIGHT;
    constant C_SAMPLES : positive := C_PIXELS / 4;

    subtype gray_t is unsigned(5 downto 0);
    subtype sample_x_t is natural range 0 to C_WIDTH / 2 - 1;
    subtype sample_y_t is natural range 0 to C_HEIGHT / 2 - 1;
    subtype sample_addr_t is natural range 0 to C_SAMPLES - 1;
    type frame_ram_t is array (sample_addr_t) of gray_t;
    signal previous_frame : frame_ram_t;
    attribute ram_style : string;
    attribute ram_style of previous_frame : signal is "block";

    signal reset_meta, reset_pclk : std_logic := '1';
    attribute ASYNC_REG : string;
    attribute ASYNC_REG of reset_meta : signal is "TRUE";
    attribute ASYNC_REG of reset_pclk : signal is "TRUE";

    signal frame_open, frame_dirty, reference_valid : std_logic := '0';
    signal expected_addr : natural range 0 to C_PIXELS - 1 := 0;
    signal column_idx    : natural range 0 to C_WIDTH - 1 := 0;
    signal row_idx       : natural range 0 to C_HEIGHT - 1 := 0;
    signal sample_idx    : sample_addr_t := 0;
    signal changed_count : natural range 0 to C_SAMPLES := 0;
    signal min_x, max_x, pending_x : sample_x_t := 0;
    signal min_y, max_y, pending_y : sample_y_t := 0;

    signal pixel_accept, sample_enable : std_logic;
    signal gray_now, old_gray, pending_gray : gray_t;
    signal ram_addr, pending_addr : sample_addr_t := 0;
    signal sample_pending : std_logic := '0';
begin
    pixel_accept <= '1' when reset_pclk = '0' and vsync = '0' and
                             frame_open = '1' and pixel_valid = '1' and
                             unsigned(pixel_addr) = expected_addr else '0';

    sample_enable <= '1' when pixel_accept = '1' and row_idx mod 2 = 0 and
                              column_idx mod 2 = 0 else '0';

    gray_now <= resize(unsigned(pixel_rgb(11 downto 8)), gray_now'length) +
                shift_left(resize(unsigned(pixel_rgb(7 downto 4)), gray_now'length), 1) +
                resize(unsigned(pixel_rgb(3 downto 0)), gray_now'length);

    process(pclk, rst)
    begin
        if rst = '1' then
            reset_meta <= '1';
            reset_pclk <= '1';
        elsif rising_edge(pclk) then
            reset_meta <= '0';
            reset_pclk <= reset_meta;
        end if;
    end process;

    -- Even-column sampling leaves the next PCLK free for the RAM write.
    ram_addr <= pending_addr when sample_pending = '1' else sample_idx;

    process(pclk)
    begin
        if rising_edge(pclk) then
            if reset_pclk = '0' then
                if sample_pending = '1' then
                    previous_frame(ram_addr) <= pending_gray;
                elsif sample_enable = '1' then
                    old_gray <= previous_frame(ram_addr);
                end if;
            end if;
        end if;
    end process;

    process(pclk)
        variable count_next : natural range 0 to C_SAMPLES;
        variable difference : gray_t;
    begin
        if rising_edge(pclk) then
            frame_done <= '0';
            if reset_pclk = '1' then
                frame_open <= '0';
                frame_dirty <= '0';
                reference_valid <= '0';
                expected_addr <= 0;
                column_idx <= 0;
                row_idx <= 0;
                sample_idx <= 0;
                sample_pending <= '0';
                changed_count <= 0;
                min_x <= sample_x_t'high;
                max_x <= 0;
                min_y <= sample_y_t'high;
                max_y <= 0;
                changed_pixels <= (others => '0');
                motion_detected <= '0';
                box_x_min <= (others => '0');
                box_x_max <= (others => '0');
                box_y_min <= (others => '0');
                box_y_max <= (others => '0');
            else
                count_next := changed_count;
                if sample_pending = '1' and reference_valid = '1' then
                    if pending_gray >= old_gray then
                        difference := pending_gray - old_gray;
                    else
                        difference := old_gray - pending_gray;
                    end if;
                    if difference >= G_DIFF_MIN then
                        count_next := count_next + 1;
                        if pending_x < min_x then
                            min_x <= pending_x;
                        end if;
                        if pending_x > max_x then
                            max_x <= pending_x;
                        end if;
                        if pending_y < min_y then
                            min_y <= pending_y;
                        end if;
                        if pending_y > max_y then
                            max_y <= pending_y;
                        end if;
                    end if;
                end if;
                changed_count <= count_next;

                sample_pending <= sample_enable;
                if sample_enable = '1' then
                    pending_addr <= sample_idx;
                    pending_gray <= gray_now;
                    pending_x <= column_idx / 2;
                    pending_y <= row_idx / 2;
                    frame_dirty <= '1';
                    if sample_idx < C_SAMPLES - 1 then
                        sample_idx <= sample_idx + 1;
                    end if;
                end if;

                if vsync = '1' then
                    -- A partial frame may already have overwritten the reference RAM.
                    if frame_dirty = '1' then
                        reference_valid <= '0';
                        changed_pixels <= (others => '0');
                        motion_detected <= '0';
                    end if;
                    frame_dirty <= '0';
                    frame_open <= '1';
                    expected_addr <= 0;
                    column_idx <= 0;
                    row_idx <= 0;
                    sample_idx <= 0;
                    changed_count <= 0;
                    min_x <= sample_x_t'high;
                    max_x <= 0;
                    min_y <= sample_y_t'high;
                    max_y <= 0;
                elsif pixel_valid = '1' and frame_open = '1' then
                    if pixel_accept = '0' then
                        frame_open <= '0';
                    elsif expected_addr = C_PIXELS - 1 then
                        frame_done <= '1';
                        frame_open <= '0';
                        frame_dirty <= '0';
                        reference_valid <= '1';
                        changed_pixels <= to_unsigned(count_next, changed_pixels'length);
                        if reference_valid = '1' and count_next >= G_MIN_PIXELS then
                            motion_detected <= '1';
                            box_x_min <= to_unsigned(min_x, box_x_min'length);
                            box_x_max <= to_unsigned(max_x, box_x_max'length);
                            box_y_min <= to_unsigned(min_y, box_y_min'length);
                            box_y_max <= to_unsigned(max_y, box_y_max'length);
                        else
                            motion_detected <= '0';
                        end if;
                    else
                        expected_addr <= expected_addr + 1;
                        if column_idx = C_WIDTH - 1 then
                            column_idx <= 0;
                            row_idx <= row_idx + 1;
                        else
                            column_idx <= column_idx + 1;
                        end if;
                    end if;
                end if;
            end if;
        end if;
    end process;
end architecture;
