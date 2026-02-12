package minimiad

import "core:fmt"
import "core:strings"

main :: proc() {
    lcd, ok := lcd_open("/dev/gpiochip0", DEFAULT_PINS_BCM)
    if !ok {
        fmt.println("lcd_open failed")
        return
    }
    defer lcd_close(&lcd)

    lcd_backlight(&lcd, true)
    lcd_set(&lcd, "MINIMIA", "HELLO WORLD")
}
