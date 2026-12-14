// smcfan: read and set Apple Silicon fan speeds through the SMC. Only F<n>Md and F<n>Tg are ever
// written, with targets clamped to the F<n>Mn / F<n>Mx limits the SMC reports. Writes need root.
#include <IOKit/IOKitLib.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define KERNEL_INDEX_SMC 2
#define SMC_COMMAND_READ_BYTES 5
#define SMC_COMMAND_WRITE_BYTES 6
#define SMC_COMMAND_READ_INDEX 8
#define SMC_COMMAND_READ_KEY_INFO 9

#define SMC_VALUE_CAPACITY 32
#define MAX_PLAUSIBLE_FANS 8

// Many T* keys are unpopulated and read 0 or garbage, and power-gated core clusters report
// placeholders up to about 8.4 C; only readings in this range count.
#define TEMPERATURE_MIN_CELSIUS 10.0f
#define TEMPERATURE_MAX_CELSIUS 125.0f

typedef struct { char major, minor, build, reserved; uint16_t release; } SMCVersion;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; uint8_t dataAttributes; } SMCKeyInfo;

// Must match the AppleSMC driver's struct layout byte for byte.
typedef struct {
    uint32_t   key;
    SMCVersion version;
    SMCPLimit  pLimitData;
    SMCKeyInfo keyInfo;
    uint8_t    result;
    uint8_t    status;
    uint8_t    command;
    uint32_t   index;
    uint8_t    bytes[SMC_VALUE_CAPACITY];
} SMCKeyData;

typedef struct {
    uint32_t type;
    uint32_t size;
    uint8_t  bytes[SMC_VALUE_CAPACITY];
} SMCValue;

typedef struct {
    float   actual_rpm;
    float   target_rpm;
    float   min_rpm;
    float   max_rpm;
    uint8_t mode;
} FanState;

typedef enum { COMMAND_STATUS, COMMAND_TEMPS, COMMAND_MAX, COMMAND_AUTO, COMMAND_PERCENT, COMMAND_SET } Command;

static io_connect_t smc_connection;

static uint32_t key_code(const char *name) {
    return ((uint32_t)name[0] << 24) | ((uint32_t)name[1] << 16) |
           ((uint32_t)name[2] << 8)  | (uint32_t)name[3];
}

static void key_name(uint32_t code, char name[5]) {
    name[0] = (code >> 24) & 0xff;
    name[1] = (code >> 16) & 0xff;
    name[2] = (code >> 8) & 0xff;
    name[3] = code & 0xff;
    name[4] = 0;
}

static kern_return_t smc_call(SMCKeyData *input, SMCKeyData *output) {
    size_t output_size = sizeof(SMCKeyData);
    return IOConnectCallStructMethod(smc_connection, KERNEL_INDEX_SMC,
                                     input, sizeof(SMCKeyData), output, &output_size);
}

static int read_value_by_code(uint32_t code, SMCValue *value) {
    SMCKeyData input, output;
    memset(value, 0, sizeof(*value));

    memset(&input, 0, sizeof(input));
    memset(&output, 0, sizeof(output));
    input.key = code;
    input.command = SMC_COMMAND_READ_KEY_INFO;
    if (smc_call(&input, &output) != KERN_SUCCESS || output.result != 0) return -1;
    value->type = output.keyInfo.dataType;
    value->size = output.keyInfo.dataSize;

    memset(&input, 0, sizeof(input));
    memset(&output, 0, sizeof(output));
    input.key = code;
    input.keyInfo.dataSize = value->size;
    input.command = SMC_COMMAND_READ_BYTES;
    if (smc_call(&input, &output) != KERN_SUCCESS || output.result != 0) return -1;
    memcpy(value->bytes, output.bytes, value->size > SMC_VALUE_CAPACITY ? SMC_VALUE_CAPACITY : value->size);
    return 0;
}

static int read_value(const char *name, SMCValue *value) {
    return read_value_by_code(key_code(name), value);
}

static int write_value(const char *name, uint32_t size, const void *bytes) {
    SMCKeyData input, output;
    memset(&input, 0, sizeof(input));
    memset(&output, 0, sizeof(output));
    input.key = key_code(name);
    input.keyInfo.dataSize = size;
    input.command = SMC_COMMAND_WRITE_BYTES;
    memcpy(input.bytes, bytes, size > SMC_VALUE_CAPACITY ? SMC_VALUE_CAPACITY : size);

    kern_return_t kernel_result = smc_call(&input, &output);
    if (kernel_result != KERN_SUCCESS) {
        fprintf(stderr, "  write %s: kern err 0x%x\n", name, kernel_result);
        return -1;
    }
    if (output.result != 0) {
        fprintf(stderr, "  write %s: SMC result %u\n", name, output.result);
        return -1;
    }
    return 0;
}

static int is_float_value(const SMCValue *value) {
    return value->type == key_code("flt ") && value->size == 4;
}

static int read_float(const char *name, float *result) {
    SMCValue value;
    if (read_value(name, &value) != 0 || !is_float_value(&value)) return -1;
    memcpy(result, value.bytes, sizeof(float));
    return 0;
}

static void fan_key(char *buffer, size_t buffer_size, int fan, const char *suffix) {
    snprintf(buffer, buffer_size, "F%d%s", fan, suffix);
}

static int read_fan_limits(int fan, float *min_rpm, float *max_rpm) {
    char min_key[8], max_key[8];
    fan_key(min_key, sizeof(min_key), fan, "Mn");
    fan_key(max_key, sizeof(max_key), fan, "Mx");
    if (read_float(min_key, min_rpm) != 0 || read_float(max_key, max_rpm) != 0) return -1;
    return 0;
}

static int fan_count(void) {
    SMCValue value;
    if (read_value("FNum", &value) != 0) return -1;
    return value.bytes[0];
}

static FanState read_fan_state(int fan) {
    FanState state = {0};
    char actual_key[8], target_key[8], min_key[8], max_key[8], mode_key[8];
    fan_key(actual_key, sizeof(actual_key), fan, "Ac");
    fan_key(target_key, sizeof(target_key), fan, "Tg");
    fan_key(min_key, sizeof(min_key), fan, "Mn");
    fan_key(max_key, sizeof(max_key), fan, "Mx");
    fan_key(mode_key, sizeof(mode_key), fan, "Md");
    read_float(actual_key, &state.actual_rpm);
    read_float(target_key, &state.target_rpm);
    read_float(min_key, &state.min_rpm);
    read_float(max_key, &state.max_rpm);
    SMCValue mode;
    if (read_value(mode_key, &mode) == 0) state.mode = mode.bytes[0];
    return state;
}

// FanBar parses these lines (parseStatus in StatusParser.swift); keep the format in sync.
static void print_fans(int count) {
    for (int fan = 0; fan < count; fan++) {
        FanState state = read_fan_state(fan);
        float range = state.max_rpm - state.min_rpm;
        int percent = range > 0 ? (int)((state.actual_rpm - state.min_rpm) / range * 100.0f + 0.5f) : 0;
        if (percent < 0) percent = 0;
        // Md: 0 = auto, 1 = forced by us, 3 = macOS thermal control (which may stop the fans).
        printf("  fan %d: %6.0f rpm (%3d%%)  target %6.0f  range %.0f-%.0f  [%s]\n",
               fan, state.actual_rpm, percent, state.target_rpm, state.min_rpm, state.max_rpm,
               state.mode == 1 ? "FORCED" : "auto");
    }
}

// Prefixes not listed here (Tf*, TP*, Th*, ...) mix real sensors with fan-curve setpoints, so they
// are only shown by `temps all`, never summarised.
typedef struct {
    const char *label;
    char        key_prefix;
    int         skips_setpoint_block;
    int         sensor_count;
    float       sum_celsius;
    float       max_celsius;
    char        hottest_key[5];
} SensorGroup;

static SensorGroup sensor_groups[] = {
    { "CPU (P)", 'p', 0, 0, 0, -1e9f, "" },
    { "CPU (E)", 'e', 0, 0, 0, -1e9f, "" },
    { "GPU",     'g', 0, 0, 0, -1e9f, "" },
    { "Battery", 'B', 0, 0, 0, -1e9f, "" },
    { "Surface", 's', 0, 0, 0, -1e9f, "" },
    { "Airflow", 'a', 1, 0, 0, -1e9f, "" },  // Ta0* keys are setpoints, not sensors.
};
#define SENSOR_GROUP_COUNT ((int)(sizeof(sensor_groups) / sizeof(sensor_groups[0])))
static int unclassified_sensor_count = 0;

static void add_to_group(const char name[5], float celsius) {
    for (int group_index = 0; group_index < SENSOR_GROUP_COUNT; group_index++) {
        SensorGroup *group = &sensor_groups[group_index];
        if (group->key_prefix != name[1]) continue;
        if (group->skips_setpoint_block && name[2] == '0') continue;
        group->sensor_count++;
        group->sum_celsius += celsius;
        if (celsius > group->max_celsius) {
            group->max_celsius = celsius;
            memcpy(group->hottest_key, name, 5);
        }
        return;
    }
    unclassified_sensor_count++;
}

static int scan_temperatures(int prints_each_sensor) {
    SMCValue key_total;
    if (read_value("#KEY", &key_total) != 0) return -1;
    uint32_t total = (uint32_t)key_total.bytes[0] << 24 | (uint32_t)key_total.bytes[1] << 16 |
                     (uint32_t)key_total.bytes[2] << 8  | key_total.bytes[3];

    for (uint32_t key_index = 0; key_index < total; key_index++) {
        SMCKeyData input, output;
        memset(&input, 0, sizeof(input));
        memset(&output, 0, sizeof(output));
        input.command = SMC_COMMAND_READ_INDEX;
        input.index = key_index;
        if (smc_call(&input, &output) != KERN_SUCCESS || output.result != 0) continue;

        char name[5];
        key_name(output.key, name);
        if (name[0] != 'T') continue;

        SMCValue value;
        if (read_value_by_code(output.key, &value) != 0 || !is_float_value(&value)) continue;
        float celsius;
        memcpy(&celsius, value.bytes, sizeof(float));
        if (!(celsius > TEMPERATURE_MIN_CELSIUS && celsius < TEMPERATURE_MAX_CELSIUS)) continue;

        add_to_group(name, celsius);
        if (prints_each_sensor) printf("  %-5s %6.1f C\n", name, celsius);
    }
    return 0;
}

// FanBar parses these lines too; keep the format in sync with parseStatus.
static void print_temperature_summary(void) {
    for (int group_index = 0; group_index < SENSOR_GROUP_COUNT; group_index++) {
        const SensorGroup *group = &sensor_groups[group_index];
        if (group->sensor_count == 0) continue;
        printf("  %-9s %5.1f C max  %5.1f C avg  (%d sensor%s, hottest %s)\n",
               group->label, group->max_celsius, group->sum_celsius / group->sensor_count,
               group->sensor_count, group->sensor_count == 1 ? "" : "s", group->hottest_key);
    }
    if (unclassified_sensor_count)
        printf("  (%d further T* keys unclassified - mixed sensors and setpoints; "
               "see 'smcfan temps all')\n", unclassified_sensor_count);
}

static float target_rpm_for(Command command, double argument, float min_rpm, float max_rpm) {
    float target;
    switch (command) {
        case COMMAND_MAX:     target = max_rpm; break;
        case COMMAND_PERCENT: target = min_rpm + (max_rpm - min_rpm) * (float)(argument / 100.0); break;
        case COMMAND_SET:     target = (float)argument; break;
        default:              target = min_rpm; break;
    }
    if (target < min_rpm) target = min_rpm;
    if (target > max_rpm) target = max_rpm;
    return target;
}

static int apply_to_fans(Command command, double argument, int count) {
    int failures = 0;
    for (int fan = 0; fan < count; fan++) {
        float min_rpm = 0, max_rpm = 0;
        if (read_fan_limits(fan, &min_rpm, &max_rpm) != 0 || max_rpm <= 0) {
            fprintf(stderr, "  fan %d: cannot read min/max, skipping\n", fan);
            failures++;
            continue;
        }
        float target = target_rpm_for(command, argument, min_rpm, max_rpm);

        char mode_key[8], target_key[8];
        fan_key(mode_key, sizeof(mode_key), fan, "Md");
        fan_key(target_key, sizeof(target_key), fan, "Tg");
        uint8_t mode = command == COMMAND_AUTO ? 0 : 1;
        if (write_value(mode_key, 1, &mode) != 0) failures++;
        if (write_value(target_key, sizeof(float), &target) != 0) failures++;

        printf("  fan %d: mode=%s target=%.0f rpm\n", fan, mode ? "forced" : "auto", target);
    }
    return failures;
}

static void print_usage(const char *program) {
    fprintf(stderr,
        "usage: %s [status|temps [all]|max|auto|pct <0-100>|set <rpm>]\n"
        "  status      fans + temperatures (no root needed)\n"
        "  temps       temperature sensors, grouped\n"
        "  temps all   list every individual sensor\n"
        "  max         force all fans to maximum\n"
        "  auto        restore automatic control (undo)\n"
        "  pct <0-100> force all fans to %% of their min..max range\n"
        "  set <rpm>   force all fans to an explicit RPM\n", program);
}

static int parse_arguments(int argc, char **argv, Command *command, double *argument, int *lists_all_sensors) {
    const char *name = argc > 1 ? argv[1] : "status";
    *argument = 0;
    *lists_all_sensors = 0;

    if (!strcmp(name, "status")) { *command = COMMAND_STATUS; return 0; }
    if (!strcmp(name, "max"))    { *command = COMMAND_MAX;    return 0; }
    if (!strcmp(name, "auto"))   { *command = COMMAND_AUTO;   return 0; }
    if (!strcmp(name, "temps")) {
        *command = COMMAND_TEMPS;
        *lists_all_sensors = argc > 2 && (!strcmp(argv[2], "all") || !strcmp(argv[2], "-a"));
        return 0;
    }
    if (!strcmp(name, "pct") || !strcmp(name, "set")) {
        if (argc < 3) { print_usage(argv[0]); return -1; }
        *command = !strcmp(name, "pct") ? COMMAND_PERCENT : COMMAND_SET;
        *argument = atof(argv[2]);
        if (*command == COMMAND_PERCENT && (*argument < 0 || *argument > 100)) {
            fprintf(stderr, "percentage must be 0-100\n");
            return -1;
        }
        if (*command == COMMAND_SET && *argument <= 0) {
            fprintf(stderr, "rpm must be positive\n");
            return -1;
        }
        return 0;
    }
    print_usage(argv[0]);
    return -1;
}

static int open_smc(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) {
        fprintf(stderr, "AppleSMC not found\n");
        return -1;
    }
    kern_return_t kernel_result = IOServiceOpen(service, mach_task_self(), 0, &smc_connection);
    IOObjectRelease(service);
    if (kernel_result != KERN_SUCCESS) {
        fprintf(stderr, "IOServiceOpen failed: 0x%x\n", kernel_result);
        return -1;
    }
    return 0;
}

static int run(Command command, double argument, int lists_all_sensors, const char *command_name) {
    if (command == COMMAND_TEMPS) {
        if (lists_all_sensors) printf("all sensors:\n");
        if (scan_temperatures(lists_all_sensors) != 0) {
            fprintf(stderr, "could not enumerate SMC keys\n");
            return 1;
        }
        if (lists_all_sensors) printf("\nsummary:\n");
        print_temperature_summary();
        return 0;
    }

    int count = fan_count();
    if (count <= 0 || count > MAX_PLAUSIBLE_FANS) {
        fprintf(stderr, "implausible fan count %d, aborting\n", count);
        return 1;
    }

    if (command == COMMAND_STATUS) {
        printf("fans:\n");
        print_fans(count);
        printf("temps:\n");
        if (scan_temperatures(0) == 0) print_temperature_summary();
        return 0;
    }

    if (geteuid() != 0) {
        print_fans(count);
        fprintf(stderr, "\nSMC writes require root -- re-run with sudo.\n");
        return 3;
    }

    printf("before:\n");
    print_fans(count);
    printf("\napplying '%s':\n", command_name);
    int failures = apply_to_fans(command, argument, count);
    printf("\nafter:\n");
    print_fans(count);

    if (failures) {
        fprintf(stderr, "\n%d write(s) failed.\n", failures);
        return 4;
    }
    if (command == COMMAND_AUTO) printf("\nAutomatic fan control restored.\n");
    else                         printf("\nDone. Undo any time with: sudo smcfan auto\n");
    return 0;
}

int main(int argc, char **argv) {
    Command command;
    double argument;
    int lists_all_sensors;
    if (parse_arguments(argc, argv, &command, &argument, &lists_all_sensors) != 0) return 2;
    if (open_smc() != 0) return 1;

    int exit_code = run(command, argument, lists_all_sensors, argc > 1 ? argv[1] : "status");
    IOServiceClose(smc_connection);
    return exit_code;
}
