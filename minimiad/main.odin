package minimiad

import "core:fmt"
import "core:strings"

main :: proc()
{
    version := gpiod_api_version()
    path := strings.clone_to_cstring("/dev/gpiochip0")
    if gpiod_is_gpiochip_device(path)
    {
        chip: ^Chip = gpiod_chip_open(path)
        chip_info: ^ChipInfo = gpiod_chip_get_info(chip)
        label := gpiod_chip_info_get_label(chip_info)
        fmt.println("gpiod version:", version)
        fmt.println("label:", label)
    }
}
