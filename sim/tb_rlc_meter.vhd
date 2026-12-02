library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_rlc_meter is
end entity;

architecture test of tb_rlc_meter is
    subtype segments_t is std_logic_vector(6 downto 0);
    type segment_table_t is array (0 to 9) of segments_t;
    constant SEGMENTS : segment_table_t := (
        "1000000", "1111001", "0100100", "0110000", "0011001",
        "0010010", "0000010", "1111000", "0000000", "0010000"
    );
    constant DASH : segments_t := "0111111";
    constant BLANK : segments_t := "1111111";
    function glyph(character_value : character) return segments_t is
    begin
        if character_value = ' ' then
            return BLANK;
        end if;
        return SEGMENTS(character'pos(character_value) - character'pos('0'));
    end function;

    signal clk : std_logic := '0';
    signal key_n : std_logic := '0';
    signal sw : std_logic_vector(1 downto 0) := "00";
    signal fin : std_logic_vector(2 downto 0) := (others => '0');
    type period_list_t is array (0 to 2) of time;
    signal periods : period_list_t := (others => 0 ns);
    signal hex0, hex1, hex2, hex3, hex4, hex5 : segments_t;
    signal ledr : std_logic_vector(9 downto 0);

    function to_period(seconds : real) return time is
    begin
        -- 10 ps precision keeps the asynchronous stimulus independent of the 20 ns clock.
        return integer(seconds * 1.0e11) * 10 ps;
    end function;

    function r_period(ohms : real) return time is
    begin
        return to_period(log(2.0) * (1_000.0 + 2.0 * ohms) * 10.0e-9);
    end function;

    function c_period(pf : real) return time is
    begin
        return to_period(log(2.0) * 101_000.0 * pf * 1.0e-12);
    end function;

    function l_period(uh : real) return time is
    begin
        return to_period(2.0 * MATH_PI * sqrt(uh * 1.0e-6 * 50.0e-9));
    end function;

    function leds_for(mode_bit, unit_bit : natural) return std_logic_vector is
        variable result : std_logic_vector(9 downto 0) := (others => '0');
    begin
        result(mode_bit) := '1';
        result(unit_bit) := '1';
        return result;
    end function;
begin
    clk <= not clk after 10 ns;

    dut : entity work.rlc_meter
        port map (clk, key_n, sw, fin(0), fin(1), fin(2), hex0, hex1, hex2, hex3, hex4, hex5, ledr);

    pulse_sources : for channel in periods'range generate
        process
        begin
            if periods(channel) = 0 ns then
                fin(channel) <= '0';
                wait on periods(channel);
            else
                wait on periods(channel) for periods(channel) / 2;
                fin(channel) <= not fin(channel);
            end if;
        end process;
    end generate;

    process
        procedure expect_display(
            name : string;
            expected : string(1 to 4);
            mode_bit, unit_bit : natural;
            limit : time
        ) is
            constant expected_leds : std_logic_vector(9 downto 0) := leds_for(mode_bit, unit_bit);
        begin
            wait until ledr = expected_leds
                and hex3 = glyph(expected(1))
                and hex2 = glyph(expected(2))
                and hex1 = glyph(expected(3))
                and hex0 = glyph(expected(4)) for limit;
            assert ledr = expected_leds
                and hex3 = glyph(expected(1))
                and hex2 = glyph(expected(2))
                and hex1 = glyph(expected(3))
                and hex0 = glyph(expected(4))
                report name & " reading or mode/unit LEDs incorrect" severity failure;
            assert hex4 = BLANK and hex5 = BLANK report "unused digits must be blank" severity failure;
            report "PASS " & name;
        end procedure;
    begin
        wait for 100 ns;
        assert ledr = "0000000000" and hex0 = BLANK report "reset display" severity failure;
        key_n <= '1';
        wait for 6 ms;
        assert ledr = "0000000001" and hex0 = DASH and hex3 = DASH report "startup without signal" severity failure;

        periods <= (r_period(100.0), c_period(470.0), l_period(1_000.0));
        expect_display("R 100 Ohm", " 100", 0, 3, 2 ms);
        periods(0) <= r_period(1_000.0);
        expect_display("R 1 kOhm", "1000", 0, 3, 2 ms);
        periods(0) <= r_period(2_345.0);
        expect_display("R 2345 Ohm", "2345", 0, 3, 3 ms);
        periods(0) <= r_period(6_789.0);
        expect_display("R 6789 Ohm", "6789", 0, 3, 5 ms);
        periods(0) <= r_period(9_999.0);
        expect_display("R 9999 Ohm", "9999", 0, 3, 7 ms);
        periods(0) <= r_period(10_000.0);
        expect_display("R 10.0 kOhm", " 100", 0, 4, 7 ms);
        periods(0) <= r_period(47_200.0);
        expect_display("R 47.2 kOhm", " 472", 0, 4, 25 ms);
        periods(0) <= r_period(1_000_000.0);
        expect_display("R 1 MOhm", "1000", 0, 5, 480 ms);

        sw <= "01";
        wait for 1 us;
        assert ledr = "0000000000" and hex0 = BLANK report "old measurement persisted after mode switch" severity failure;
        periods(1) <= c_period(100.0);
        expect_display("C 100 pF", " 100", 1, 6, 7 ms);
        periods(1) <= c_period(9_999.0);
        expect_display("C 9999 pF", "9999", 1, 6, 25 ms);
        periods(1) <= c_period(10_000.0);
        expect_display("C 10 nF", "1000", 1, 7, 25 ms);
        periods(1) <= c_period(50.0);
        wait until hex1 = "1000111" and hex0 = "0100011" for 13 ms;
        assert hex1 = "1000111" and hex0 = "0100011" and ledr = "0000000010"
            report "low capacitance indication" severity failure;
        report "PASS Lo";

        sw <= "10";
        periods(2) <= l_period(100.0);
        expect_display("L 100 uH", " 100", 2, 8, 8 ms);
        periods(2) <= l_period(10_000.0);
        expect_display("L 10 mH", "1000", 2, 9, 8 ms);
        periods(2) <= l_period(90_000.0);
        wait until hex1 = "0001001" and hex0 = "1111001" for 15 ms;
        assert hex1 = "0001001" and hex0 = "1111001" and ledr = "0000000100"
            report "high inductance indication" severity failure;
        report "PASS HI";

        periods(2) <= l_period(1_000.0);
        expect_display("L 1000 uH", "1000", 2, 8, 12 ms);
        periods(2) <= 0 ns;
        wait until hex0 = DASH for 32 ms;
        assert ledr = "0000000100" and hex0 = DASH and hex1 = DASH
            and hex2 = DASH and hex3 = DASH report "missing signal timeout" severity failure;
        report "PASS signal timeout";

        periods(2) <= l_period(1_000.0);
        expect_display("L recovery after timeout", "1000", 2, 8, 5 ms);
        sw <= "11";
        wait for 6 ms;
        assert ledr = "0000000000" and hex0 = BLANK and hex3 = BLANK
            report "disabled mode" severity failure;
        report "PASS disabled mode";
        report "All DE1-SoC RLC checks passed";
        std.env.finish;
    end process;
end architecture;
