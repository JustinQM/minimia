package minimiad

import "core:os/os2"
import "core:os"
import "core:fmt"
import "core:net"
import "core:strings"

MIA_IP_PATH :: "/usr/bin/minimia/mia_ip.txt"

check_connection :: proc(ip: string) -> bool
{
    desc := os2.Process_Desc {
	command = []string{"ping", "-c", "1", "-W", "1", ip},
    }

    state, _, _, err := os2.process_exec(desc, context.temp_allocator)
    if err != os2.ERROR_NONE {
        return false
    }

    return state.exited && state.exit_code == 0
}

verify_connection :: proc() -> (local_ip: string, ok: bool, err_msg: string) {
    adapter := "eth0" // TODO: not hardcoded

    desc := os2.Process_Desc{ command = []string{"ip", "-o", "-4", "addr", "show", "dev", adapter} }
    state, stdout, stderr, err := os2.process_exec(desc, context.temp_allocator)

    if err != nil || state.exit_code != 0 {
        e := strings.trim_space(string(stderr))
        if len(e) == 0 do e = "EXECUTION ERROR"
        fmt.println("Verify Connection Error:", e)
        return "", false, "EXECUTION ERROR"
    }

    out := strings.trim_space(string(stdout))
    if len(out) == 0 {
        return "", false, fmt.tprintf("%s DISCONNECT", adapter)
    }

    if nl := strings.index_byte(out, '\n'); nl >= 0 {
        out = out[:nl]
    }

    s := out
    _, _ = strings.fields_iterator(&s) // "2:"
    dev, ok_dev := strings.fields_iterator(&s)
    fam, ok_fam := strings.fields_iterator(&s)
    addr_cidr, ok_addr := strings.fields_iterator(&s)
    if !ok_dev || !ok_fam || !ok_addr || dev != adapter || fam != "inet" {
        return "", false, fmt.tprintf("%s DISCONNECT", adapter)
    }

    ip := addr_cidr
    if slash := strings.index_byte(ip, '/'); slash >= 0 {
        ip = ip[:slash]
    }

    _, ip_ok := net.parse_ip4_address(ip)
    if !ip_ok {
        return "", false, fmt.tprintf("%s DISCONNECT", adapter)
    }

    local_ip = strings.clone(ip, allocator = context.allocator)

    desc = os2.Process_Desc{ command = []string{"ip", "-4", "route", "show", "default"} }
    state, stdout, stderr, err = os2.process_exec(desc, context.temp_allocator)

    if err != nil || state.exit_code != 0 {
        e := strings.trim_space(string(stderr))
        if len(e) == 0 do e = "EXECUTION ERROR"
        fmt.println("Verify Connection Error:", e)
        return local_ip, false, "EXECUTION ERROR"
    }

    route := strings.trim_space(string(stdout))
    if len(route) == 0 {
        return local_ip, false, "NO GATEWAY"
    }

    t := route
    gateway := ""
    prev := ""
    for {
        tok, ok_tok := strings.fields_iterator(&t)
        if !ok_tok do break
        if prev == "via" {
            gateway = tok
            break
        }
        prev = tok
    }
    if len(gateway) == 0 {
        return local_ip, false, "NO GATEWAY"
    }

    _, gw_ok := net.parse_ip4_address(gateway)
    if !gw_ok {
        return local_ip, false, fmt.tprintf("@%s", gateway)
    }

    if !check_connection(gateway)   do return local_ip, false, "GATEWAY TIMEOUT"
    if !check_connection("8.8.8.8") do return local_ip, false, "INTERNET TIMEOUT"

    data, read_ok := os.read_entire_file(MIA_IP_PATH, context.allocator)
    if !read_ok do return local_ip, false, "MIA IPFILE ERROR"
    defer delete(data, context.allocator)

    text := strings.trim_space(string(data))

    u := text
    mia_ip, tok_ok := strings.fields_iterator(&u)
    extra, extra_ok := strings.fields_iterator(&u)
    if !tok_ok || extra_ok {
        return local_ip, false, "MIA IPFILE ERROR"
    }

    _, mia_ok := net.parse_ip4_address(mia_ip)
    if !mia_ok do return local_ip, false, "MIA IPFILE BAD IP"

    if !check_connection(mia_ip) do return local_ip, false, "MIA TIMEOUT"
    return local_ip, true, ""
}
