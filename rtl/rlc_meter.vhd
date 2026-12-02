library ieee;
use ieee.std_logic_1164.all;
use work.rlc_types.all;

entity rlc_meter is
    port (
        clock_50, key_n : in std_logic;
        sw : in std_logic_vector(1 downto 0);
        fin_r, fin_c, fin_l : in std_logic;
        hex0, hex1, hex2, hex3, hex4, hex5 : out std_logic_vector(6 downto 0);
        ledr : out std_logic_vector(9 downto 0)
    );
end entity;

architecture rtl of rlc_meter is
    constant SETTLE_CYCLES : positive := 250_000; -- 5 ms at 50 MHz
    signal reset_pipe : std_logic_vector(1 downto 0) := (others => '1');
    signal reset : std_logic;
    signal switch_meta, switch_sync : std_logic_vector(1 downto 0);
    signal pulse_meta, pulse_sync : std_logic_vector(2 downto 0);
    signal candidate : std_logic_vector(1 downto 0);
    signal settle_count : natural range 0 to SETTLE_CYCLES;
    signal selected_mode, display_mode : mode_t;
    signal selected_pulse, mode_ready, clear : std_logic;
    signal ticks : ticks_t;
    signal sample_ready, signal_lost : std_logic;
    signal digits : digits_t;
    signal unit_out : unit_t;
    signal status : status_t;
begin
    process (clock_50, key_n)
    begin
        if key_n = '0' then
            reset_pipe <= (others => '1');
        elsif rising_edge(clock_50) then
            reset_pipe <= reset_pipe(0) & '0';
        end if;
    end process;
    reset <= reset_pipe(1);

    process (clock_50)
    begin
        if rising_edge(clock_50) then
            switch_meta <= sw;
            switch_sync <= switch_meta;
            pulse_meta <= fin_l & fin_c & fin_r;
            pulse_sync <= pulse_meta;
            if reset = '1' then
                candidate <= "11";
                settle_count <= 0;
            elsif switch_sync /= candidate then
                candidate <= switch_sync;
                settle_count <= 0;
            elsif settle_count < SETTLE_CYCLES then
                settle_count <= settle_count + 1;
            end if;
        end if;
    end process;

    selected_mode <= decode_mode(candidate);
    mode_ready <= '1' when settle_count = SETTLE_CYCLES and candidate = switch_sync
                           and selected_mode /= disabled and reset = '0' else '0';
    display_mode <= selected_mode when mode_ready = '1' else disabled;
    with selected_mode select selected_pulse <=
        pulse_sync(0) when resistance,
        pulse_sync(1) when capacitance,
        pulse_sync(2) when inductance,
        '0' when disabled;

    capture : entity work.period_capture
        port map (clock_50, reset, mode_ready, selected_pulse, ticks, sample_ready, signal_lost);

    clear <= not mode_ready or signal_lost;
    convert : entity work.rlc_convert
        port map (clock_50, clear, sample_ready, selected_mode, ticks, digits, unit_out, status);

    display : entity work.rlc_display
        port map (display_mode, digits, unit_out, status, hex0, hex1, hex2, hex3, ledr);

    hex4 <= (others => '1');
    hex5 <= (others => '1');
end architecture;
