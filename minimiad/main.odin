package minimiad

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

MINIMIA_VERSION :: "MINIMIA 2.0.0"

POLLING_WAIT_TIME :: 12

STAGE_FILE :: "/run/minimia-stage"

STAGE_POLL_INTERVAL :: 250 * time.Millisecond
CONN_POLL_INTERVAL  :: time.Duration(POLLING_WAIT_TIME) * time.Second
FAST_POLL_INTERVAL :: 500 * time.Millisecond

LCD_COLS :: 16

Daemon_State :: struct
{
    last_stage_poll: time.Time,
    last_conn_poll:  time.Time,

    stage:     string,
    stage_msg: string,

    last_ip:    string,
    last_err:   string,
    conn_ok:    bool,
    conn_times: int,

    shown_top:    string,
    shown_bottom: string,

    fb_anim_last: time.Time,
    fb_anim_pos:  int,
}

free_string_if_any :: proc(s: ^string)
{
    if s^ != ""
    {
        delete(s^)
        s^ = ""
    }
}

clamp16_view :: proc(s: string) -> string
{
    if len(s) <= LCD_COLS do return s
    return s[:LCD_COLS]
}

read_trimmed_file_view :: proc(path: string, allocator := context.temp_allocator) -> (data: []u8, s: string, ok: bool)
{
    if !os.exists(path) do return nil, "", false

    file_data, read_ok := os.read_entire_file(path, allocator)
    if !read_ok do return nil, "", false

    s = strings.trim_space(string(file_data))
    return file_data, s, true
}

lcd_set_if_changed :: proc(lcd: ^LCD, st: ^Daemon_State, top, bottom: string)
{
    top := clamp16_view(top)
    bottom := clamp16_view(bottom)

    if st.shown_top == top
    {
        if st.shown_bottom == bottom do return
    }

    free_string_if_any(&st.shown_top)
    free_string_if_any(&st.shown_bottom)

    st.shown_top, _ = strings.clone(top)
    st.shown_bottom, _ = strings.clone(bottom)

    lcd_set(lcd, top, bottom)
}

run_splashscreen :: proc(lcd: ^LCD)
{
    gpiod_version := gpiod_api_version()

    lcd_backlight(lcd, true)
    msg := fmt.tprintf("GPIOD %s", string(gpiod_version))
    lcd_set(lcd, MINIMIA_VERSION, msg)
    time.sleep(3 * time.Second)

    lcd_set(lcd, MINIMIA_VERSION, "By Justin O. &")
    time.sleep(3 * time.Second)

    lcd_set(lcd, MINIMIA_VERSION, "Connor A. 2026")
    time.sleep(3 * time.Second)
}

wait_for_lan_at_boot :: proc(lcd: ^LCD, st: ^Daemon_State)
{
    lcd_backlight(lcd, true)
    lcd_set_if_changed(lcd, st, MINIMIA_VERSION, "BOOTING...")
    time.sleep(3 * time.Second)

    for
    {
        ip, ok, err := verify_connection()
        defer delete(ip)

        if ip != ""
        {
            free_string_if_any(&st.last_ip)
            free_string_if_any(&st.last_err)

            st.last_ip, _ = strings.clone(ip)
            if err != "" do st.last_err, _ = strings.clone(err)

            st.conn_ok = ok
            st.conn_times = 0
            return
        }

        if err != "" do lcd_set_if_changed(lcd, st, "ERROR:", err)
        else do lcd_set_if_changed(lcd, st, MINIMIA_VERSION, "BOOTING...")

        time.sleep(FAST_POLL_INTERVAL)
    }
}

parse_stage :: proc(line: string) -> (stage: string, msg: string)
{
    if line == "" do return "ready", ""

    if strings.has_prefix(line, "error:")
    {
        rest := strings.trim_space(line[len("error:"):])
        if rest == "" do rest = "unknown"
        return "error", rest
    }

    return line, ""
}

poll_stage :: proc(st: ^Daemon_State)
{
    if time.since(st.last_stage_poll) < STAGE_POLL_INTERVAL do return
    st.last_stage_poll = time.now()

    data, stage_line, ok := read_trimmed_file_view(STAGE_FILE)
    if ok
    {
        defer delete(data, context.temp_allocator)
    } else {
        stage_line = ""
    }

    stage, msg := parse_stage(stage_line)

    free_string_if_any(&st.stage)
    free_string_if_any(&st.stage_msg)

    st.stage, _ = strings.clone(stage)
    if msg != ""
    {
        st.stage_msg, _ = strings.clone(msg)
    }
}

poll_connection :: proc(st: ^Daemon_State)
{
    interval := CONN_POLL_INTERVAL
    if st.stage != "" && st.stage != "ready" do interval = FAST_POLL_INTERVAL
    else if !st.conn_ok do interval = FAST_POLL_INTERVAL

    if time.since(st.last_conn_poll) < interval do return
    st.last_conn_poll = time.now()

    ip, ok, err := verify_connection()
    defer delete(ip)

    free_string_if_any(&st.last_ip)
    free_string_if_any(&st.last_err)

    st.last_ip, _ = strings.clone(ip)
    if err != ""
    {
        st.last_err, _ = strings.clone(err)
    }

    if st.stage != "" && st.stage != "ready"
    {
        st.conn_ok = ok
        st.conn_times = 0
        return
    }

    st.conn_times += 1
    if !st.conn_ok do st.conn_times = 0
    st.conn_ok = ok
}

render_stage_ui_if_needed :: proc(lcd: ^LCD, st: ^Daemon_State) -> bool
{
    if st.stage == "" do return false
    if st.stage == "ready" do return false

    if st.stage == "error"
    {
        lcd_backlight(lcd, true)
        bottom := st.stage_msg
        if bottom == "" do bottom = "unknown"
        lcd_set_if_changed(lcd, st, "ERROR", bottom)
        return true
    }

    if st.stage == "tailscale_check"
    {
        lcd_backlight(lcd, true)
        lcd_set_if_changed(lcd, st, "TAILSCALE", "CHECKING")
        return true
    }

    if st.stage == "tailscale_needs_login" || st.stage == "tailscale_login_waiting"
    {
        lcd_backlight(lcd, true)

        if st.last_ip == "" do lcd_set_if_changed(lcd, st, "ERROR", "NO IP")
        else do lcd_set_if_changed(lcd, st, "LOGIN AT", st.last_ip)

        return true
    }

    if st.stage == "applying_firewall"
    {
        lcd_backlight(lcd, true)
        lcd_set_if_changed(lcd, st, "FIREWALL", "APPLYING")
        return true
    }

    lcd_backlight(lcd, true)
    lcd_set_if_changed(lcd, st, "SETUP", st.stage)
    return true
}

render_connection_ui :: proc(lcd: ^LCD, st: ^Daemon_State)
{
    if !st.conn_ok
    {
        lcd_backlight(lcd, true)

        if st.last_err != ""
        {
            if st.last_ip != ""
            {
                lcd_set_if_changed(lcd, st, st.last_ip, st.last_err)
            } else {
                lcd_set_if_changed(lcd, st, "NO IP", st.last_err)
            }
        } else {
            lcd_set_if_changed(lcd, st, "CHECKING", "CONNECTION")
        }
        return
    }

    if st.conn_times > 5 do lcd_backlight(lcd, false)

    lcd_set_if_changed(lcd, st, "OK", st.last_ip)

    //TODO: Figure out why this is sometimes 0 or 1 when
    //we go from !ok -> ok
    if st.conn_times < 2
    {
        for _ in 0..<2
        {
            lcd_backlight(lcd, true)
            time.sleep(500 * time.Millisecond)
            lcd_backlight(lcd, false)
            time.sleep(500 * time.Millisecond)
            lcd_backlight(lcd, true)
            time.sleep(500 * time.Millisecond)
        }
        st.conn_times = 2
    }
}

main :: proc()
{
    fmt.println("starting minimia...")

    lcd, ok := lcd_open("/dev/gpiochip0", DEFAULT_PINS_BCM)
    if !ok
    {
        fmt.println("lcd_open failed")
        return
    }
    defer lcd_close(&lcd)

    fmt.println("minimia lcd initialized...")

    st: Daemon_State

    run_splashscreen(&lcd)
    lcd_backlight(&lcd, true)

    if cloud_init_in_progress()
    {
        firstboot(&lcd, &st)
        return
    }

    wait_for_lan_at_boot(&lcd, &st)

    for
    {
        poll_stage(&st)
        poll_connection(&st)

        if render_stage_ui_if_needed(&lcd, &st)
        {
            time.sleep(100 * time.Millisecond)
            continue
        }

        render_connection_ui(&lcd, &st)
        time.sleep(100 * time.Millisecond)
    }
}
