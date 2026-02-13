package minimiad

import "core:fmt"
import "core:strings"
import "core:time"

MINIMIA_VERSION :: "MINIMIA 2.0.0"

POLLING_WAIT_TIME :: 12

main :: proc() 
{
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

    lcd_set(&lcd, MINIMIA_VERSION, "By Justin O. -")
    time.sleep(3 * time.Second)

    lcd_set(&lcd, MINIMIA_VERSION, "& Connor A. 2026")
    time.sleep(3 * time.Second)

    fmt.println("check connection loop start...")
    lcd_set(&lcd, "CHECKING", "CONNECTION...")

    done: bool = false
    timestamp := time.now()
    times := 0
    for !done
    {
        if time.since(timestamp) / time.Second > POLLING_WAIT_TIME
        {
            timestamp = time.now()
            ip, ok, err := verify_connection()
            defer(delete(ip))
            if !ok
            {
                fmt.println("connection failure:", ip)
                lcd_backlight(&lcd, true)
                if err != ""
                {
                    lcd_set(&lcd, ip, err)
                    time.sleep(5 * time.Second)
                }
                times += 1
                continue
            }

            fmt.println("connection success:", ip)
            if times == 2 do lcd_backlight(&lcd, false)
            lcd_set(&lcd, "OK", ip)

            if times == 0
            {
                for i in 0..<5
                {
                    lcd_backlight(&lcd, false)
                    time.sleep(500 * time.Millisecond)
                    lcd_backlight(&lcd, true)
                    time.sleep(500 * time.Millisecond)
                }
            }

            times += 1
        }

        time.sleep(100 * time.Millisecond)
    }
}
