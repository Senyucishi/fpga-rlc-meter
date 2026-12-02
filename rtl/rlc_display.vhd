library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.rlc_types.all;

entity rlc_display is
    port (
        mode : in mode_t;
        digits : in digits_t;
        unit_in : in unit_t;
        status : in status_t;
        hex0, hex1, hex2, hex3 : out std_logic_vector(6 downto 0);
        ledr : out std_logic_vector(9 downto 0)
    );
end entity;

architecture rtl of rlc_display is
    subtype segments_t is std_logic_vector(6 downto 0);
    -- DE1-SoC uses active-low gfedcba. The board does not route DP.
    constant BLANK : segments_t := "1111111";
    constant DASH  : segments_t := "0111111";

    function seven_segment(digit : unsigned(3 downto 0)) return segments_t is
    begin
        case to_integer(digit) is
            when 0 => return "1000000";
            when 1 => return "1111001";
            when 2 => return "0100100";
            when 3 => return "0110000";
            when 4 => return "0011001";
            when 5 => return "0010010";
            when 6 => return "0000010";
            when 7 => return "1111000";
            when 8 => return "0000000";
            when 9 => return "0010000";
            when others => return BLANK;
        end case;
    end function;
begin
    process (mode, digits, unit_in, status)
        variable decimal_places : natural range 0 to 3;
        variable significant : boolean;
        type display_t is array (0 to 3) of segments_t;
        variable segments : display_t;
        variable leds : std_logic_vector(9 downto 0);
    begin
        leds := (others => '0');
        case mode is
            when resistance  => leds(0) := '1';
            when capacitance => leds(1) := '1';
            when inductance  => leds(2) := '1';
            when disabled    => null;
        end case;
        segments := (others => BLANK);
        if mode /= disabled then
            case status is
                when waiting =>
                    segments := (others => DASH);
                when too_low =>
                    segments(1) := "1000111"; -- L
                    segments(0) := "0100011"; -- o
                when too_high =>
                    segments(1) := "0001001"; -- H
                    segments(0) := "1111001"; -- I
                when reading =>
                    decimal_places := 0;
                    case unit_in is
                        when ohm        => leds(3) := '1';
                        when kiloohm    => leds(4) := '1'; decimal_places := 1;
                        when megaohm    => leds(5) := '1'; decimal_places := 3;
                        when picofarad  => leds(6) := '1';
                        when nanofarad  => leds(7) := '1'; decimal_places := 2;
                        when microhenry => leds(8) := '1';
                        when millihenry => leds(9) := '1'; decimal_places := 2;
                        when no_unit    => null;
                    end case;
                    significant := false;
                    for position in 3 downto 0 loop
                        -- Keep the units digit and every digit after the implied decimal point.
                        significant := significant or position <= decimal_places
                            or digits(4 * position + 3 downto 4 * position) /= 0;
                        if significant then
                            segments(position) := seven_segment(digits(4 * position + 3 downto 4 * position));
                        end if;
                    end loop;
            end case;
        end if;
        hex3 <= segments(3);
        hex2 <= segments(2);
        hex1 <= segments(1);
        hex0 <= segments(0);
        ledr <= leds;
    end process;
end architecture;
