library ieee;
use ieee.std_logic_1164.all;

entity motion_box_cdc is
    generic (G_WIDTH : positive := 31);
    port (
        src_clk  : in  std_logic;
        src_rst  : in  std_logic;
        src_data : in  std_logic_vector(G_WIDTH - 1 downto 0);
        dst_clk  : in  std_logic;
        dst_rst  : in  std_logic;
        dst_data : out std_logic_vector(G_WIDTH - 1 downto 0) := (others => '0')
    );
end entity;

architecture rtl of motion_box_cdc is
    signal reset_meta, reset_src : std_logic := '1';
    signal src_hold, data_meta, data_sync : std_logic_vector(G_WIDTH - 1 downto 0) :=
        (others => '0');
    signal req, req_meta, req_sync, req_ready : std_logic := '0';
    signal ack, ack_meta, ack_sync : std_logic := '0';

    attribute ASYNC_REG : string;
    attribute ASYNC_REG of reset_meta, reset_src : signal is "TRUE";
    attribute ASYNC_REG of req_meta, req_sync : signal is "TRUE";
    attribute ASYNC_REG of ack_meta, ack_sync : signal is "TRUE";
    attribute ASYNC_REG of data_meta, data_sync : signal is "TRUE";
begin
    process(src_clk, src_rst)
    begin
        if src_rst = '1' then
            reset_meta <= '1';
            reset_src <= '1';
        elsif rising_edge(src_clk) then
            reset_meta <= '0';
            reset_src <= reset_meta;
        end if;
    end process;

    process(src_clk)
    begin
        if rising_edge(src_clk) then
            if reset_src = '1' then
                src_hold <= (others => '0');
                req <= '0';
                ack_meta <= '0';
                ack_sync <= '0';
            else
                ack_meta <= ack;
                ack_sync <= ack_meta;
                -- Keep the entire result stable until VGA acknowledges it.
                if req = ack_sync and src_data /= src_hold then
                    src_hold <= src_data;
                    req <= not req;
                end if;
            end if;
        end if;
    end process;

    process(dst_clk)
    begin
        if rising_edge(dst_clk) then
            if dst_rst = '1' then
                req_meta <= '0';
                req_sync <= '0';
                req_ready <= '0';
                data_meta <= (others => '0');
                data_sync <= (others => '0');
                dst_data <= (others => '0');
                ack <= '0';
            else
                req_meta <= req;
                req_sync <= req_meta;
                -- Give the data bus an extra destination clock to settle.
                req_ready <= req_sync;
                data_meta <= src_hold;
                data_sync <= data_meta;
                if req_ready /= ack then
                    dst_data <= data_sync;
                    ack <= req_ready;
                end if;
            end if;
        end if;
    end process;
end architecture;
