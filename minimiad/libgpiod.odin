package minimiad

import "core:fmt"
import "core:c"

when ODIN_OS == .Linux && ODIN_ARCH == .arm64 
{
    // statically link with the pi's libgpiod
    foreign import gpiod "system:libgpiod.a"
} 
else 
{
    foreign import gpiod "system:gpiod"
}

Chip :: struct {}
ChipInfo :: struct {}
LineInfo :: struct {}
LineRequest :: struct {}
InfoEvent :: struct {}
RequestConfig :: struct {}
LineConfig :: struct {}
LineSettings :: struct {}
EdgeEvent :: struct {}
EdgeEventBuffer :: struct {}

LineValue :: enum c.int 
{
    LINE_VALUE_ERROR    = -1,
    LINE_VALUE_INACTIVE = 0,
    LINE_VALUE_ACTIVE   = 1,
}

LineDirection :: enum c.int 
{
    LINE_DIRECTION_AS_IS  = 1,
    LINE_DIRECTION_INPUT  = 2,
    LINE_DIRECTION_OUTPUT = 3,
}

LineEdge :: enum c.int 
{
    LINE_EDGE_NONE    = 1,
    LINE_EDGE_RISING  = 2,
    LINE_EDGE_FALLING = 3,
    LINE_EDGE_BOTH    = 4,
}

LineBias :: enum c.int 
{
    LINE_BIAS_AS_IS     = 1,
    LINE_BIAS_UNKNOWN   = 2,
    LINE_BIAS_DISABLED  = 3,
    LINE_BIAS_PULL_UP   = 4,
    LINE_BIAS_PULL_DOWN = 5,
}

LineDrive :: enum c.int 
{
    LINE_DRIVE_PUSH_PULL   = 1,
    LINE_DRIVE_OPEN_DRAIN  = 2,
    LINE_DRIVE_OPEN_SOURCE = 3,
}

LineClock :: enum c.int 
{
    LINE_CLOCK_MONOTONIC = 1,
    LINE_CLOCK_REALTIME  = 2,
    LINE_CLOCK_HTE       = 3,
}

InfoEventType :: enum c.int
{
    INFO_EVENT_LINE_REQUESTED      = 1,
    INFO_EVENT_LINE_RELEASED       = 2,
    INFO_EVENT_LINE_CONFIG_CHANGED = 3,
}

EdgeEventType :: enum c.int
{
    EDGE_EVENT_RISING_EDGE  = 1,
    EDGE_EVENT_FALLING_EDGE = 2,
}

foreign gpiod 
{
    // GPIO CHIP
    gpiod_chip_open :: proc(path: cstring) -> ^Chip ---
    gpiod_chip_close :: proc(chip: ^Chip) ---
    gpiod_chip_get_info :: proc(chip: ^Chip) -> ^ChipInfo ---
    gpiod_chip_get_path :: proc(chip: ^Chip) -> cstring ---
    gpiod_chip_get_line_info :: proc(chip: ^Chip, offset: c.uint) -> ^LineInfo ---
    gpiod_chip_watch_line_info :: proc(chip: ^Chip, offset: c.uint) -> ^LineInfo ---
    gpiod_chip_unwatch_line_info :: proc(chip: ^Chip, offset: c.uint) -> c.int ---
    gpiod_chip_get_fd :: proc(chip: ^Chip) -> c.int ---
    gpiod_chip_wait_info_event :: proc(chip: ^Chip, timeout_ns: c.int64_t) -> c.int ---
    gpiod_chip_read_info_event :: proc(chip: ^Chip) -> ^InfoEvent ---
    gpiod_chip_get_line_offset_from_name :: proc(chip: ^Chip, name: cstring) -> c.int ---
    gpiod_chip_request_lines :: proc(chip: ^Chip, req_cfg: ^RequestConfig, line_cfg: ^LineConfig) -> ^LineRequest ---

    //CHIP INFO
    gpiod_chip_info_free :: proc(info: ^ChipInfo) ---
    gpiod_chip_info_get_name :: proc(info: ^ChipInfo) -> cstring ---
    gpiod_chip_info_get_label :: proc(info: ^ChipInfo) -> cstring ---
    gpiod_chip_info_get_num_lines :: proc(info: ^ChipInfo) -> c.int ---

    //LINE INFORMATION
    gpiod_line_info_free :: proc(info: ^LineInfo) ---
    gpiod_line_info_copy :: proc(info: ^LineInfo) -> ^LineInfo ---
    gpiod_line_info_get_offset :: proc(info: ^LineInfo) -> c.uint ---
    gpiod_line_info_get_name :: proc(info: ^LineInfo) -> cstring ---
    gpiod_line_info_is_used :: proc(info: ^LineInfo) -> c.bool ---
    gpiod_line_info_get_consumer :: proc(info: ^LineInfo) -> cstring ---
    gpiod_line_info_get_direction :: proc(info: ^LineInfo) -> LineDirection ---
    gpiod_line_info_get_edge_detection :: proc(info: ^LineInfo) -> LineEdge ---
    gpiod_line_info_get_bias :: proc(info: ^LineInfo) -> LineBias ---
    gpiod_line_info_get_drive :: proc(info: ^LineInfo) -> LineDrive ---
    gpiod_line_info_is_active_low :: proc(info: ^LineInfo) -> c.bool ---
    gpiod_line_info_is_debounced :: proc(info: ^LineInfo) -> c.bool ---
    gpiod_line_info_get_debounce_period_us :: proc(info: ^LineInfo) -> c.uint64_t ---
    gpiod_line_info_get_event_clock :: proc(info: ^LineInfo) -> LineClock ---

    //LINE WATCH
    gpiod_info_event_free :: proc(event: ^InfoEvent) ---
    gpiod_info_event_get_event_type :: proc(event: ^InfoEvent) -> InfoEventType ---
    gpiod_info_event_get_timestamp_ns :: proc(event: ^InfoEvent) -> c.uint64_t ---
    gpiod_info_event_get_line_info :: proc(event: ^InfoEvent) -> ^LineInfo ---

    //LINE SETTINGS
    gpiod_line_settings_new :: proc() -> ^LineSettings ---
    gpiod_line_settings_free :: proc(settings: ^LineSettings) ---
    gpiod_line_settings_reset :: proc(settings: ^LineSettings) ---
    gpiod_line_settings_copy :: proc(settings: ^LineSettings) -> ^LineSettings ---
    gpiod_line_settings_set_direction :: proc(settings: ^LineSettings, direction: LineDirection) -> c.int ---
    gpiod_line_settings_get_direction :: proc(settings: ^LineSettings) -> LineDirection ---
    gpiod_line_settings_set_edge_detection :: proc(settings: ^LineSettings, edge: LineEdge) -> c.int ---
    gpiod_line_settings_get_edge_detection :: proc(settings: ^LineSettings) -> LineSettings ---
    gpiod_line_settings_set_bias :: proc(settings: ^LineSettings, bias: LineBias) -> c.int ---
    gpiod_line_settings_get_bias :: proc(settings: ^LineSettings) -> LineBias ---
    gpiod_line_settings_set_drive :: proc(settings: ^LineSettings, drive: LineDrive) -> c.int ---
    gpiod_line_settings_get_drive :: proc(settings: ^LineSettings) -> LineDrive ---
    gpiod_line_settings_set_active_low :: proc(settings: ^LineSettings, active_low: c.bool) ---
    gpiod_line_settings_get_active_low :: proc(settings: ^LineSettings) -> c.bool ---
    gpiod_line_settings_set_debounce_period_us :: proc(settings: ^LineSettings, period: c.uint64_t) ---
    gpiod_line_settings_get_debounce_period_us :: proc(settings: ^LineSettings) -> c.uint64_t ---
    gpiod_line_settings_set_event_clock :: proc(settings: ^LineSettings, event_clock: LineClock) -> c.int ---
    gpiod_line_settings_get_event_clock :: proc(settings: ^LineSettings) -> LineClock ---
    gpiod_line_settings_set_output_value :: proc(settings: ^LineSettings, value: LineValue) -> c.int ---
    gpiod_line_settings_get_output_value :: proc(settings: ^LineSettings) -> LineValue ---

    //LINE CONFIG
    gpiod_line_config_new :: proc() -> ^LineConfig ---
    gpiod_line_config_free :: proc(config: ^LineConfig) ---
    gpiod_line_config_reset :: proc(config: ^LineConfig) ---
    gpiod_line_config_add_line_settings :: proc(config: ^LineConfig, offsets: ^c.uint, num_offsets: int, settings: ^LineSettings) -> c.int ---
    gpiod_line_config_get_line_settings :: proc(config: ^LineConfig, offset: c.uint) -> ^LineSettings ---
    gpiod_line_config_set_output_values :: proc(config: ^LineConfig, values: ^LineValue, num_values: c.size_t) -> c.int ---
    gpiod_line_config_get_num_configured_offsets :: proc(config: ^LineConfig) -> c.size_t ---
    gpiod_line_config_get_configured_offsets :: proc(config: ^LineConfig, offsets: ^c.uint, max_offsets: c.size_t) -> c.size_t ---

    //REQUEST CONFIG
    gpiod_request_config_new :: proc() -> ^RequestConfig ---
    gpiod_request_config_free :: proc(config: ^RequestConfig) ---
    gpiod_request_config_set_consumer :: proc(config: ^RequestConfig, consumer: cstring) ---
    gpiod_request_config_get_consumer :: proc(config: ^RequestConfig) -> cstring ---
    gpiod_request_config_set_event_buffer_size :: proc(config: ^RequestConfig, event_buffer_size: c.size_t) ---
    gpiod_request_config_get_event_buffer_size :: proc(config: ^RequestConfig) -> c.size_t ---

     //LINE REQUEST
    gpiod_line_request_release :: proc(request: ^LineRequest) ---
    gpiod_line_request_get_chip_name :: proc(request: ^LineRequest) -> cstring ---
    gpiod_line_request_get_num_requested_lines :: proc(request: ^LineRequest) -> c.size_t ---
    gpiod_line_request_get_requested_offsets :: proc(request: ^LineRequest, offsets: ^c.uint, max_offsets: c.size_t) -> c.size_t ---
    gpiod_line_request_get_value :: proc(request: ^LineRequest, offset: c.uint) -> LineValue ---
    gpiod_line_request_get_values_subset :: proc(request: ^LineRequest, num_values: c.size_t, offsets: ^c.uint, values: ^LineValue) -> c.int ---
    gpiod_line_request_get_values :: proc(request: ^LineRequest, values: ^LineValue) -> c.int ---
    gpiod_line_request_set_value :: proc(request: ^LineRequest, offset: c.uint, value: LineValue) -> c.int ---
    gpiod_line_request_set_values_subset :: proc(request: ^LineRequest, num_values: c.size_t, offsets: ^c.uint, values: ^LineValue) -> c.int ---
    gpiod_line_request_set_values :: proc(request: ^LineRequest, values: ^LineValue) -> c.int ---
    gpiod_line_request_reconfigure_lines :: proc(request: ^LineRequest, config: ^LineConfig) -> c.int ---
    gpiod_line_request_get_fd :: proc(request: ^LineRequest) -> c.int ---
    gpiod_line_request_wait_edge_events :: proc(request: ^LineRequest, timeout_ns: c.int64_t) -> c.int ---
    gpiod_line_request_read_edge_events :: proc(request: ^LineRequest, buffer: ^EdgeEventBuffer, max_events: c.size_t) -> c.int ---

    //EDGE EVENT
    gpiod_edge_event_free :: proc(event: ^EdgeEvent) ---
    gpiod_edge_event_copy :: proc(event: ^EdgeEvent) -> ^EdgeEvent ---
    gpiod_edge_event_get_event_type :: proc(event: ^EdgeEvent) -> EdgeEventType ---
    gpiod_edge_event_get_timestamp_ns :: proc(event: ^EdgeEvent) -> c.uint64_t ---
    gpiod_edge_event_get_line_offset :: proc(event: ^EdgeEvent) -> c.uint ---
    gpiod_edge_event_get_global_seqno :: proc(event: ^EdgeEvent) -> c.ulong ---
    gpiod_edge_event_get_line_seqno :: proc(event: ^EdgeEvent) -> c.ulong ---
    gpiod_edge_event_buffer_new :: proc(capacity: c.size_t) -> ^EdgeEventBuffer ---
    gpiod_edge_event_buffer_get_capacity :: proc(buffer: ^EdgeEventBuffer) -> c.size_t ---
    gpiod_edge_event_buffer_free :: proc(buffer: ^EdgeEventBuffer) ---
    gpiod_edge_event_buffer_get_event :: proc(buffer: ^EdgeEventBuffer, index: c.ulong) -> ^EdgeEvent ---
    gpiod_edge_event_buffer_get_num_events :: proc(buffer: ^EdgeEventBuffer) -> c.size_t --- 

    //MISC
    gpiod_is_gpiochip_device :: proc(path: cstring) -> c.bool ---
    gpiod_api_version :: proc() -> cstring ---
}
