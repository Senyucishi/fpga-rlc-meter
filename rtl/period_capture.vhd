library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.rlc_types.all;

entity period_capture is
    port (
        clk, reset, enabled, pulse : in std_logic;
        ticks : out ticks_t;
        sample_ready, signal_lost : out std_logic
    );
end entity;

architecture rtl of period_capture is
    -- 50 MHz, 30 ms maximum between accepted rising edges.
    constant TIMEOUT_CYCLES : positive := 1_500_000;
    constant WINDOW_PERIODS : positive := 16;
    signal previous_pulse, armed : std_logic;
    signal period_index : natural range 0 to WINDOW_PERIODS - 1;
    signal idle_cycles : natural range 0 to TIMEOUT_CYCLES;
    signal elapsed : ticks_t;
begin
    process (clk)
    begin
        if rising_edge(clk) then
            sample_ready <= '0';
            signal_lost <= '0';
            previous_pulse <= pulse;
            if reset = '1' or enabled = '0' then
                armed <= '0';
                period_index <= 0;
                idle_cycles <= 0;
                elapsed <= (others => '0');
                ticks <= (others => '0');
            else
                if pulse = '1' and previous_pulse = '0' then
                    idle_cycles <= 0;
                    if armed = '0' then
                        armed <= '1';
                        period_index <= 0;
                        elapsed <= (others => '0');
                    elsif period_index = WINDOW_PERIODS - 1 then
                        ticks <= elapsed + 1;
                        sample_ready <= '1';
                        period_index <= 0;
                        elapsed <= (others => '0');
                    else
                        period_index <= period_index + 1;
                        elapsed <= elapsed + 1;
                    end if;
                elsif idle_cycles < TIMEOUT_CYCLES - 1 then
                    idle_cycles <= idle_cycles + 1;
                    if armed = '1' then
                        elapsed <= elapsed + 1;
                    end if;
                elsif idle_cycles = TIMEOUT_CYCLES - 1 then
                    idle_cycles <= TIMEOUT_CYCLES;
                    armed <= '0';
                    signal_lost <= '1';
                end if;
            end if;
        end if;
    end process;
end architecture;
