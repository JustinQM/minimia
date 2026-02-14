package minimiad

import "core:os"
import "core:strings"
import "core:time"
import libc "core:c/libc"

CLOUD_BOOT_FINISHED :: "/var/lib/cloud/instance/boot-finished"
MINIMIA_FIRSTBOOT_DONE :: "/var/lib/minimia/firstboot-done"

FIRSTBOOT_STAGE_FILE :: "/run/minimia-firstboot-stage"

FB_ANIM_INTERVAL :: 300 * time.Millisecond

cloud_init_done :: proc() -> bool 
{
    return os.exists(MINIMIA_FIRSTBOOT_DONE) || os.exists(CLOUD_BOOT_FINISHED)
}

cloud_init_in_progress :: proc() -> bool 
{
    return !cloud_init_done()
}

request_reboot :: proc() -> bool 
{
    cmd := strings.clone_to_cstring("systemctl reboot --no-wall")
    rc := libc.system(cmd)
    return rc == 0
}

firstboot_parse_stage :: proc(line: string) -> (stage: string, msg: string) 
{
    if line == "" do return "", ""

    s := strings.trim_space(line)

    if strings.has_prefix(s, "error:") 
    {
        rest := strings.trim_space(s[len("error:"):])
        if rest == "" do rest = "unknown"
        return "error", rest
    }

    return s, ""
}

firstboot_poll_stage :: proc(st: ^Daemon_State)
{
    if time.since(st.last_stage_poll) < STAGE_POLL_INTERVAL do return
    st.last_stage_poll = time.now()

    data, stage_line, ok := read_trimmed_file_view(FIRSTBOOT_STAGE_FILE)
    if ok {
        defer delete(data, context.temp_allocator)
    } else {
        // If the file isn't there yet (or read failed), keep whatever stage we had.
        return
    }

    stage, msg := firstboot_parse_stage(stage_line)

    if stage == "" && msg == "" do return

    free_string_if_any(&st.stage)
    free_string_if_any(&st.stage_msg)

    st.stage, _ = strings.clone(stage)
    if msg != "" {
        st.stage_msg, _ = strings.clone(msg)
    }
}

firstboot_idle_anim_line :: proc(st: ^Daemon_State) -> string
{
    if time.since(st.fb_anim_last) >= FB_ANIM_INTERVAL
    {
        st.fb_anim_last = time.now()
        st.fb_anim_pos = (st.fb_anim_pos + 1) % LCD_COLS
    }

    buf := make([]u8, LCD_COLS, context.temp_allocator)
    for i in 0..<LCD_COLS { buf[i] = ' ' }

    buf[st.fb_anim_pos] = '#'
    return string(buf)
}

firstboot_render_stage :: proc(lcd: ^LCD, st: ^Daemon_State)
{
    lcd_backlight(lcd, true)

    bottom := ""

    if st.stage == ""
    {
        bottom = firstboot_idle_anim_line(st)
    }
    else if st.stage == "error"
    {
        bottom = st.stage_msg
        if bottom == "" do bottom = "unknown"
    }
    else
    {
        bottom = st.stage
    }

    if st.stage == "ready_for_reboot" && cloud_init_in_progress()
    {
        bottom = "finalizing..."
    }

    lcd_set_if_changed(lcd, st, "INSTALLING...", bottom)
}

firstboot :: proc(lcd: ^LCD, st: ^Daemon_State)
{
    if st.fb_anim_pos < 0 || st.fb_anim_pos >= LCD_COLS do st.fb_anim_pos = 0

    for {
        firstboot_poll_stage(st)
        firstboot_render_stage(lcd, st)

        if cloud_init_done() && st.stage == "ready_for_reboot" 
        {
            lcd_set_if_changed(lcd, st, "INSTALL", "COMPLETE")
            time.sleep(7 * time.Second)
            lcd_set_if_changed(lcd, st, "REBOOTING", "MINIMIA...")
            time.sleep(3 * time.Second)
            ok := request_reboot()
            if !ok
            {
                lcd_set_if_changed(lcd, st, "ERROR", "REBOOT FAILED")
                for { time.sleep(10 * time.Second) }
            }
            return
        }

        time.sleep(100 * time.Millisecond)
    }
}
