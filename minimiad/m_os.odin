package minimiad

import "core:os/os2"
import "base:runtime"

/*
Execute the process and capture stdout and stderr streams.

This procedure creates a new process, with a given command and environment
strings as parameters, and waits until the process finishes execution. While
the process is running, this procedure accumulates the output of its stdout
and stderr streams and returns byte slices containing the captured data from
the streams.

This procedure expects that `stdout` and `stderr` fields of the `desc` parameter
are left at default, i.e. a `nil` value. You can not capture stdout/stderr and
redirect it to a file at the same time.

This procedure does not free `stdout` and `stderr` slices before an error is
returned. Make sure to call `delete` on these slices.
*/

/* Why is this here?
    This is the process_exec function from inside core:os/os2. However, it has a serious flaw ->
    it leaks the FD on each process call. Since we are running this in a loop, we run out of FDs

    because of this, we ship our own version of the function used specifically to fix this issue
*/
@(require_results)
process_exec :: proc(
    desc: os2.Process_Desc,
    allocator: runtime.Allocator,
) -> (
    state: os2.Process_State,
    stdout: []u8,
    stderr: []u8,
    err: os2.Error,
)
{
    assert(desc.stdout == nil)
    assert(desc.stderr == nil)

    stdout_r, stdout_w := os2.pipe() or_return
    defer os2.close(stdout_r)

    stderr_r, stderr_w := os2.pipe() or_return
    defer os2.close(stderr_r)

    process: os2.Process

    {
        defer os2.close(stdout_w)
        defer os2.close(stderr_w)

        d := desc
        d.stdout = stdout_w
        d.stderr = stderr_w

        process = os2.process_start(d) or_return
    }

    defer _ = os2.process_close(process)

    {
        out_b: [dynamic]u8
        out_b.allocator = allocator

        err_b: [dynamic]u8
        err_b.allocator = allocator

        buf: [1024]u8 = ---

        stdout_done, stderr_done, has_data: bool

        for err == nil && (!stdout_done || !stderr_done)
        {
            n := 0

            if !stdout_done
            {
                has_data, err = os2.pipe_has_data(stdout_r)
                if has_data
                {
                    n, err = os2.read(stdout_r, buf[:])
                }

                switch err
                {
                case nil:
                    _, err = append(&out_b, ..buf[:n])
                case .EOF, .Broken_Pipe:
                    stdout_done = true
                    err = nil
                }
            }

            if err == nil && !stderr_done
            {
                n = 0
                has_data, err = os2.pipe_has_data(stderr_r)
                if has_data
                {
                    n, err = os2.read(stderr_r, buf[:])
                }

                switch err
                {
                case nil:
                    _, err = append(&err_b, ..buf[:n])
                case .EOF, .Broken_Pipe:
                    stderr_done = true
                    err = nil
                }
            }
        }

        stdout = out_b[:]
        stderr = err_b[:]
    }

    if err != nil
    {
        state, _ = os2.process_wait(process, timeout = 0)

        if !state.exited
        {
            _ = os2.process_kill(process)
            state, _ = os2.process_wait(process)
        }

        return
    }

    state, err = os2.process_wait(process)
    return
}
