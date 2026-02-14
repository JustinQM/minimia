package minimiad

import "core:c"
import libc "core:c/libc"
import "core:strings"
import "core:time"
import "core:fmt"

REG_DATA :: true
REG_INSTR :: false

LCD_CLEARDISPLAY :: u8(0x01)
LCD_RETURNHOME :: u8(0x02)
LCD_ENTRYMODESET :: u8(0x04)
LCD_DISPLAYCONTROL :: u8(0x08)
LCD_CURSORSHIFT :: u8(0x10)
LCD_FUNCTIONSET :: u8(0x20)
LCD_SETCGRAMADDR :: u8(0x40)
LCD_SETDDRAMADDR :: u8(0x80)
LCD_ENTRYRIGHT :: u8(0x00)
LCD_ENTRYLEFT :: u8(0x02)
LCD_ENTRYSHIFTINCREMENT :: u8(0x01)
LCD_ENTRYSHIFTDECREMENT :: u8(0x00)
LCD_DISPLAYON :: u8(0x04)
LCD_DISPLAYOFF :: u8(0x00)
LCD_CURSORON :: u8(0x02)
LCD_CURSOROFF :: u8(0x00)
LCD_BLINKON :: u8(0x01)
LCD_BLINKOFF :: u8(0x00)
LCD_DISPLAYMOVE :: u8(0x08)
LCD_CURSORMOVE :: u8(0x00)
LCD_MOVERIGHT :: u8(0x04)
LCD_MOVELEFT :: u8(0x00)
LCD_8BITMODE :: u8(0x10)
LCD_4BITMODE :: u8(0x00)
LCD_2LINE :: u8(0x08)
LCD_1LINE :: u8(0x00)
LCD_5X10DOTS :: u8(0x04)
LCD_5X8DOTS :: u8(0x00)

Pins :: struct
{
    rs: c.uint,
    e:  c.uint,
    d4: c.uint,
    d5: c.uint,
    d6: c.uint,
    d7: c.uint,
    a:  c.uint
}

//old pins were (15,16,21,22,23,24,12) but
//gpiod uses BCM offsets
DEFAULT_PINS_BCM :: Pins{
    rs = 22,
    e  = 23,
    d4 = 9,
    d5 = 25,
    d6 = 11,
    d7 = 8,
    a  = 18,
}

LCD :: struct
{
    chip: ^Chip,
    request: ^LineRequest,
    
    pins: Pins,

    cols: int,
    rows: int,
    row_offset: [2]u8,

    display_function: u8,
    display_mode: u8,
    display_control: u8,

    data_offsets: [4]c.uint,
}

fail :: proc(msg: string) -> (lcd: LCD, ok: bool) 
{
    errp := libc.errno()
    err  := errp^

    err_cstr := libc.strerror(err)
    err_str, _ := strings.clone_from_cstring(err_cstr, context.temp_allocator)

    fmt.eprintfln("{} (errno={}): {}", msg, err, err_str)
    return lcd, false
}

lcd_open :: proc(chip_path: string, pins: Pins) -> (lcd: LCD, ok: bool)
{
    path := strings.clone_to_cstring(chip_path)
    if !gpiod_is_gpiochip_device(path) do return fail("gpiod: path is not valid gpio device")

    chip := gpiod_chip_open(path)
    if chip == nil do return fail("gpiod: could not open chip")

    settings := gpiod_line_settings_new()
    if settings == nil
    {
        gpiod_chip_close(chip)
        return fail("gpiod: could not create line settings")
    }

    gpiod_line_settings_set_direction(settings, LineDirection.LINE_DIRECTION_OUTPUT)
    gpiod_line_settings_set_output_value(settings, LineValue.LINE_VALUE_INACTIVE)

    config := gpiod_line_config_new()
    if config == nil
    {
        gpiod_line_settings_free(settings)
        gpiod_chip_close(chip)
        return fail("gpiod: could not create line config")
    }

    offsets := [7]c.uint{pins.rs, pins.e, pins.d4, pins.d5, pins.d6, pins.d7, pins.a}
    if gpiod_line_config_add_line_settings(config, &offsets[0], len(offsets), settings) == -1
    {
        gpiod_line_config_free(config) 
        gpiod_line_settings_free(settings)
        gpiod_chip_close(chip)
        return fail("gpiod: could not add line settings to config")
    }

    request_config := gpiod_request_config_new()
    if request_config == nil
    {
        gpiod_line_config_free(config) 
        gpiod_line_settings_free(settings)
        gpiod_chip_close(chip)
        return fail("gpiod: could not create request config")
    }

    consumer := strings.clone_to_cstring("minimia-lcd")
    gpiod_request_config_set_consumer(request_config, consumer)

    request := gpiod_chip_request_lines(chip, request_config, config)
    gpiod_request_config_free(request_config)
    gpiod_line_config_free(config)
    gpiod_line_settings_free(settings)

    if request == nil
    {
        gpiod_chip_close(chip)
        return fail("gpiod: coult not create request")
    }

    lcd = LCD {
        chip = chip,
        request = request,
        pins = pins,

        cols = 16,
        rows = 2,
        row_offset = [2]u8{0x00, 0x40},

        display_function = LCD_4BITMODE | LCD_2LINE | LCD_5X8DOTS,
        display_mode = LCD_ENTRYLEFT | LCD_ENTRYSHIFTDECREMENT,
        display_control = LCD_DISPLAYON | LCD_CURSOROFF | LCD_BLINKOFF,

        data_offsets = [4]c.uint{pins.d4, pins.d5, pins.d6, pins.d7}
    }

    lcd_bus_reset(&lcd)
    time.sleep(50 * time.Millisecond)

    lcd_set_pin(&lcd, pins.rs, false)
    lcd_set_pin(&lcd, pins.e, false)
    lcd_set_pin(&lcd, pins.a, false)

    //4 bit mode handshake
    lcd_write4bits(&lcd, 0x03)
    time.sleep(4_500 * time.Microsecond)

    lcd_write4bits(&lcd, 0x03)
    time.sleep(4_500 * time.Microsecond)

    lcd_write4bits(&lcd, 0x03)
    time.sleep(150 * time.Microsecond)

    lcd_write4bits(&lcd, 0x02)

    lcd_command(&lcd, LCD_FUNCTIONSET | lcd.display_function)
    lcd_display(&lcd)
    lcd_clear(&lcd)
    lcd_command(&lcd, LCD_ENTRYMODESET | lcd.display_mode)

    return lcd, true
}

lcd_close :: proc(lcd: ^LCD)
{
    if lcd.request != nil
    {
        lcd_shutdown(lcd)
        gpiod_line_request_release(lcd.request)
        lcd.request = nil
    }

    if lcd.chip != nil
    {
        gpiod_chip_close(lcd.chip)
        lcd.chip = nil
    }
}

lcd_shutdown :: proc(lcd: ^LCD)
{
    lcd_clear(lcd)
    lcd_home(lcd)

    time.sleep(5 * time.Millisecond)

    lcd_nodisplay(lcd)
    time.sleep(2 * time.Millisecond)

    lcd_set_pin(lcd, lcd.pins.a, false)

    lcd_bus_reset(lcd)
    time.sleep(20 * time.Millisecond) 
}

lcd_set_pin :: proc(lcd: ^LCD, offset: c.uint, on: bool) -> c.int
{
    v := LineValue.LINE_VALUE_INACTIVE
    if on do v = LineValue.LINE_VALUE_ACTIVE
    return gpiod_line_request_set_value(lcd.request, offset, v)
}

lcd_pulse_enable  :: proc(lcd: ^LCD)
{
    lcd_set_pin(lcd, lcd.pins.e, false)
    time.sleep(1 * time.Microsecond)

    lcd_set_pin(lcd, lcd.pins.e, true)
    time.sleep(1 * time.Microsecond)

    lcd_set_pin(lcd, lcd.pins.e, false)
    time.sleep(1 * time.Microsecond)
}

lcd_write4bits :: proc(lcd: ^LCD, value: u8)
{
    values := [4]LineValue{}

    for i in 0..<4
    {
        if ((value >> u8(i)) & 0x01) == 1
        {
            values[i] = LineValue.LINE_VALUE_ACTIVE
        }
        else
        {
            values[i] = LineValue.LINE_VALUE_INACTIVE
        }
    }
    gpiod_line_request_set_values_subset(lcd.request, 4, &lcd.data_offsets[0], &values[0])
    
    lcd_pulse_enable(lcd)
}

lcd_send :: proc(lcd: ^LCD, value: u8, mode: bool)
{
    lcd_set_pin(lcd, lcd.pins.rs, mode)
    lcd_write4bits(lcd, value >> 4)
    lcd_write4bits(lcd, value)
}

lcd_command :: proc(lcd: ^LCD, value: u8)
{
    lcd_send(lcd, value, REG_INSTR)
}

lcd_write :: proc(lcd: ^LCD, value: u8)
{
    lcd_send(lcd, value, REG_DATA)
}

lcd_clear :: proc(lcd: ^LCD)
{
    lcd_command(lcd, LCD_CLEARDISPLAY)
    time.sleep(2 * time.Millisecond)
}

lcd_home :: proc(lcd: ^LCD)
{
    lcd_command(lcd, LCD_RETURNHOME)
    time.sleep(2 * time.Millisecond)
}

lcd_set_cursor :: proc(lcd: ^LCD, col: int, row: int)
{
    r := row
    if r >= len(lcd.row_offset) do r = len(lcd.row_offset) - 1

    lcd_command(lcd, LCD_SETDDRAMADDR | (u8(col) + lcd.row_offset[r]))
}

lcd_display :: proc(lcd: ^LCD)
{
    lcd.display_control |= LCD_DISPLAYON
    lcd_command(lcd, LCD_DISPLAYCONTROL | lcd.display_control)
}

lcd_nodisplay :: proc(lcd: ^LCD)
{
    lcd.display_control &= ~LCD_DISPLAYON
    lcd_command(lcd, LCD_DISPLAYCONTROL | lcd.display_control)
}

lcd_backlight :: proc(lcd: ^LCD, on: bool)
{
    lcd_set_pin(lcd, lcd.pins.a, on)
}

lcd_print :: proc(lcd: ^LCD, s: string)
{
    for i in 0..<len(s)
    {
        lcd_write(lcd, s[i])
    }
}

lcd_set :: proc(lcd: ^LCD, line1: string, line2: string)
{
    lcd_clear(lcd)
    lcd_home(lcd)

    n := len(line1)
    if n > 0
    {
        if n > 16 do n = 16
        for i in 0..<n
        {
            lcd_write(lcd, line1[i])
        }
    }

    lcd_set_cursor(lcd, 0, 1)

    n = len(line2)
    if n > 0
    {
        if n > 16 do n = 16
        for i in 0..<n
        {
            lcd_write(lcd, line2[i])
        }
    }
}

lcd_bus_reset :: proc(lcd: ^LCD)
{
    lcd_set_pin(lcd, lcd.pins.rs, false)
    lcd_set_pin(lcd, lcd.pins.e, false)
    lcd_set_pin(lcd, lcd.pins.a, false)

    zeros := [4]LineValue { 
                        LineValue.LINE_VALUE_INACTIVE, 
                        LineValue.LINE_VALUE_INACTIVE, 
                        LineValue.LINE_VALUE_INACTIVE, 
                        LineValue.LINE_VALUE_INACTIVE
                        }

    gpiod_line_request_set_values_subset(lcd.request, 4, &lcd.data_offsets[0], &zeros[0])
}
