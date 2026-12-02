library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package rlc_types is
    type mode_t is (resistance, capacitance, inductance, disabled);
    type unit_t is (no_unit, ohm, kiloohm, megaohm, picofarad, nanofarad, microhenry, millihenry);
    type status_t is (waiting, reading, too_low, too_high);
    subtype ticks_t is unsigned(24 downto 0);
    subtype digits_t is unsigned(15 downto 0);

    function decode_mode(sw : std_logic_vector(1 downto 0)) return mode_t;
end package;

package body rlc_types is
    function decode_mode(sw : std_logic_vector(1 downto 0)) return mode_t is
    begin
        case sw is
            when "00" => return resistance;
            when "01" => return capacitance;
            when "10" => return inductance;
            when others => return disabled;
        end case;
    end function;
end package body;
