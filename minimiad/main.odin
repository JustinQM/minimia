package minimiad

import "core:fmt"
import "core:strings"
import "core:time"

MINIMIA_VERSION :: "MINIMIA 2.0.0"

main :: proc() {
    fmt.println("starting minimia...")
    lcd, ok := lcd_open("/dev/gpiochip0", DEFAULT_PINS_BCM)
    if !ok {
        fmt.println("lcd_open failed")
        return
    }
    defer lcd_close(&lcd)
    fmt.println("minimia lcd initialized...")

    gpiod_version := gpiod_api_version()

    lcd_backlight(&lcd, true)
    message := fmt.tprintf("GPIOD %s", string(gpiod_version))
    lcd_set(&lcd, MINIMIA_VERSION, message)
    time.sleep(3 * time.Second)

    lcd_set(&lcd, MINIMIA_VERSION, "By Justin O. &")
    time.sleep(3 * time.Second)

    lcd_set(&lcd, MINIMIA_VERSION, "Connor A. 2026")
    time.sleep(3 * time.Second)

}
