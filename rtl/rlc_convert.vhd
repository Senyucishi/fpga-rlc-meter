library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.rlc_types.all;

entity rlc_convert is
    port (
        clk, clear, sample_ready : in std_logic;
        mode : in mode_t;
        ticks : in ticks_t;
        digits : out digits_t;
        unit_out : out unit_t;
        status : out status_t
    );
end entity;

architecture rtl of rlc_convert is
    -- Gain constants for 16 periods at 50 MHz; see README for derivation.
    constant R_GAIN : unsigned(28 downto 0) := to_unsigned(387270501, 29);
    constant C_GAIN : unsigned(28 downto 0) := to_unsigned(76687228, 29);
    constant L_GAIN : unsigned(19 downto 0) := to_unsigned(870342, 20);
    constant R_OFFSET : integer range -4095 to 4095 := -500;
    constant C_OFFSET : integer range -4095 to 4095 := 0;
    constant L_OFFSET : integer range -4095 to 4095 := 0;
    constant RC_ROUND : unsigned(53 downto 0) := shift_left(to_unsigned(1, 54), 31);
    constant L_ROUND : unsigned(55 downto 0) := shift_left(to_unsigned(1, 56), 39);

    type state_t is (idle, multiply_rc, square_l, multiply_l, round_value, format_value, encode_bcd);
    signal state : state_t;
    signal sample_mode : mode_t;
    signal sample_ticks : ticks_t;
    signal rc_product : unsigned(53 downto 0);
    signal l_squared : unsigned(35 downto 0);
    signal l_product : unsigned(55 downto 0);
    subtype value_t is unsigned(21 downto 0);
    signal value, binary_digits : value_t;
    signal bcd : unsigned(27 downto 0);
    signal bit_index : natural range 0 to value_t'length - 1;
    signal next_unit : unit_t;
    signal discard_digits : natural range 0 to 3;
begin
    process (clk)
        variable scaled : value_t;
        variable offset : integer range -4095 to 4095;
        variable adjusted : integer range -4095 to 4_198_398;
        variable lower_limit, upper_limit : natural;
        variable shifted_bcd : unsigned(bcd'range);
    begin
        if rising_edge(clk) then
            if clear = '1' then
                state <= idle;
                digits <= (others => '0');
                unit_out <= no_unit;
                status <= waiting;
            else
                case state is
                    when idle =>
                        if sample_ready = '1' then
                            sample_mode <= mode;
                            sample_ticks <= ticks;
                            if mode = inductance then
                                if ticks(24 downto 18) /= 0 then
                                    status <= too_high;
                                    unit_out <= no_unit;
                                else
                                    state <= square_l;
                                end if;
                            else
                                state <= multiply_rc;
                            end if;
                        end if;
                    when multiply_rc =>
                        if sample_mode = resistance then
                            rc_product <= sample_ticks * R_GAIN;
                        else
                            rc_product <= sample_ticks * C_GAIN;
                        end if;
                        state <= round_value;
                    when square_l =>
                        l_squared <= sample_ticks(17 downto 0) * sample_ticks(17 downto 0);
                        state <= multiply_l;
                    when multiply_l =>
                        l_product <= l_squared * L_GAIN;
                        state <= round_value;
                    when round_value =>
                        if sample_mode = inductance then
                            scaled := resize(shift_right(l_product + L_ROUND, 40), value'length);
                        else
                            scaled := resize(shift_right(rc_product + RC_ROUND, 32), value'length);
                        end if;
                        case sample_mode is
                            when resistance  => offset := R_OFFSET;
                            when capacitance => offset := C_OFFSET;
                            when inductance  => offset := L_OFFSET;
                            when disabled    => offset := 0;
                        end case;
                        adjusted := to_integer(scaled) + offset;
                        if adjusted < 0 then
                            value <= (others => '0');
                        elsif adjusted > 2 ** value'length - 1 then
                            value <= (others => '1');
                        else
                            value <= to_unsigned(adjusted, value'length);
                        end if;
                        state <= format_value;
                    when format_value =>
                        -- A 5% guard band permits readings near the nominal endpoints.
                        lower_limit := 95;
                        upper_limit := 10_500;
                        if sample_mode = resistance then
                            lower_limit := 95;
                            upper_limit := 1_050_000;
                        end if;
                        if value < lower_limit or value > upper_limit then
                            if value < lower_limit then
                                status <= too_low;
                            else
                                status <= too_high;
                            end if;
                            unit_out <= no_unit;
                            state <= idle;
                        else
                            binary_digits <= value;
                            discard_digits <= 0;
                            case sample_mode is
                                when resistance =>
                                    if value < 10_000 then
                                        next_unit <= ohm;
                                    elsif value < 999_950 then
                                        next_unit <= kiloohm;
                                        binary_digits <= value + 50;
                                        discard_digits <= 2;
                                    else
                                        next_unit <= megaohm;
                                        binary_digits <= value + 500;
                                        discard_digits <= 3;
                                    end if;
                                when capacitance =>
                                    if value < 10_000 then
                                        next_unit <= picofarad;
                                    else
                                        next_unit <= nanofarad;
                                        binary_digits <= value + 5;
                                        discard_digits <= 1;
                                    end if;
                                when inductance =>
                                    if value < 10_000 then
                                        next_unit <= microhenry;
                                    else
                                        next_unit <= millihenry;
                                        binary_digits <= value + 5;
                                        discard_digits <= 1;
                                    end if;
                                when disabled => next_unit <= no_unit;
                            end case;
                            bit_index <= value_t'length - 1;
                            bcd <= (others => '0');
                            state <= encode_bcd;
                        end if;
                    when encode_bcd =>
                        shifted_bcd := bcd;
                        for digit in 0 to 6 loop
                            if shifted_bcd(4 * digit + 3 downto 4 * digit) >= 5 then
                                shifted_bcd(4 * digit + 3 downto 4 * digit) :=
                                    shifted_bcd(4 * digit + 3 downto 4 * digit) + 3;
                            end if;
                        end loop;
                        shifted_bcd := shifted_bcd(26 downto 0) & binary_digits(bit_index);
                        bcd <= shifted_bcd;
                        if bit_index = 0 then
                            digits <= resize(shift_right(shifted_bcd, 4 * discard_digits), digits'length);
                            unit_out <= next_unit;
                            status <= reading;
                            state <= idle;
                        else
                            bit_index <= bit_index - 1;
                        end if;
                end case;
            end if;
        end if;
    end process;
end architecture;
