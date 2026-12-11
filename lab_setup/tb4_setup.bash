#!/usr/bin/env bash
#
# JMU CS354 TurtleBot 4 shell environment
# Installed as /opt/jmu/cs354/tb4_setup.bash and sourced by /etc/bash.bashrc.
#
# Per-user selection is stored in ~/.config/jmu_tb4/selection.
# Valid physical selections come from /opt/jmu/cs354/tb4_setup.conf.
# S selects the simulator. ALL selects every configured physical robot.

# Load site-wide fleet configuration from the same directory as this script.
_JMU_TB4_SETUP_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
_JMU_TB4_SITE_CONFIG="${_JMU_TB4_SETUP_DIR}/tb4_setup.conf"

if [ -r "$_JMU_TB4_SITE_CONFIG" ]; then
    source "$_JMU_TB4_SITE_CONFIG"
else
    echo "WARNING: JMU TurtleBot site configuration was not found:"
    echo "         $_JMU_TB4_SITE_CONFIG"
    PHYSICAL_ROBOTS=()
    SIM_NAMESPACE="/robotsim1"
fi

# ROS / DDS site defaults.  These may also be set in tb4_setup.conf
# before this point if we later want to make them site-configurable.
PHYSICAL_ROS_DOMAIN_ID="${PHYSICAL_ROS_DOMAIN_ID:-42}"
SIM_ROS_DOMAIN_ID="${SIM_ROS_DOMAIN_ID:-43}"
SIM_FASTDDS_PROFILE="${SIM_FASTDDS_PROFILE:-${_JMU_TB4_SETUP_DIR}/fastdds/localhost-128.xml}"
PHYSICAL_FASTDDS_TEMPLATE="${PHYSICAL_FASTDDS_TEMPLATE:-${_JMU_TB4_SETUP_DIR}/fastdds/wifi.xml.in}"

# ROS environment: base -> JMU infrastructure -> student overlay
if [ -r /opt/ros/jazzy/setup.bash ]; then
    source /opt/ros/jazzy/setup.bash
else
    echo "WARNING: /opt/ros/jazzy/setup.bash was not found."
fi

if [ -r /opt/jmu/cs354/ros/local_setup.bash ]; then
    source /opt/jmu/cs354/ros/local_setup.bash
else
    echo "WARNING: JMU CS354 ROS installation was not found."
fi

if [ -r "$HOME/dev_ws/install/local_setup.bash" ]; then
    source "$HOME/dev_ws/install/local_setup.bash"
fi

export RMW_IMPLEMENTATION=rmw_fastrtps_cpp

# Use human-readable timestamps for ROS console log messages.
export RCUTILS_CONSOLE_OUTPUT_FORMAT="[{severity}] [{date_time_with_ms}] [{name}]: {message}"

_JMU_TB4_CONFIG_DIR="$HOME/.config/jmu_tb4"
_JMU_TB4_SELECTION_FILE="$_JMU_TB4_CONFIG_DIR/selection"

# Return success only when the requested number is explicitly listed in
# PHYSICAL_ROBOTS.  This protects against both invalid menu input and a
# manually edited per-user selection file.
_jmu_tb4_is_physical_robot()
{
    local candidate="$1"
    local robot

    [[ "$candidate" =~ ^[1-9][0-9]*$ ]] || return 1

    for robot in "${PHYSICAL_ROBOTS[@]}"; do
        if [ "$candidate" = "$robot" ]; then
            return 0
        fi
    done

    return 1
}

_jmu_tb4_robot_choices()
{
    local IFS=,
    printf '%s' "${PHYSICAL_ROBOTS[*]}"
}

# Build ROS_DISCOVERY_SERVER while preserving Fast DDS server IDs.
# Server ID N must occupy position N in the semicolon-separated list, so
# unconfigured IDs are represented by empty entries.
_jmu_tb4_discovery_server_for()
{
    local selection="$1"
    local max_robot=0
    local robot
    local i
    local locator
    local result=""

    if [ "$selection" = "ALL" ]; then
        [ "${#PHYSICAL_ROBOTS[@]}" -gt 0 ] || return 1

        for robot in "${PHYSICAL_ROBOTS[@]}"; do
            if (( robot > max_robot )); then
                max_robot="$robot"
            fi
        done
    else
        _jmu_tb4_is_physical_robot "$selection" || return 1
        max_robot="$selection"
    fi

    for ((i=0; i<=max_robot; i++)); do
        if (( i > 0 )); then
            result="${result};"
        fi

        locator=""
        if [ "$selection" = "ALL" ]; then
            if _jmu_tb4_is_physical_robot "$i"; then
                locator="tb${i}.cs.jmu.edu:11811"
            fi
        elif (( i == selection )); then
            locator="tb${i}.cs.jmu.edu:11811"
        fi

        result="${result}${locator}"
    done

    printf '%s' "$result"
}

# Generate the tested physical-robot DDS profile for the current wireless
# IPv4 address. Keep SHM and allow only Wi-Fi for UDP; never fall back to
# unrestricted DDS if Wi-Fi is unavailable. This runs only for physical
# selections (including ALL), never for simulation.
_jmu_tb4_generate_wifi_profile()
{
    local wifi_if wifi_ip cache_dir profile temporary
    local -a interfaces addresses

    if [ ! -r "$PHYSICAL_FASTDDS_TEMPLATE" ] ||
       ! grep -q '@WIFI_IP@' "$PHYSICAL_FASTDDS_TEMPLATE"; then
        echo "ERROR: Missing or invalid physical Fast DDS template:" >&2
        echo "       $PHYSICAL_FASTDDS_TEMPLATE" >&2
        return 1
    fi

    if ! command -v nmcli >/dev/null || ! command -v ip >/dev/null; then
        echo "ERROR: Physical robot selection requires nmcli and ip." >&2
        return 1
    fi

    mapfile -t interfaces < <(
        LC_ALL=C nmcli -t -f DEVICE,TYPE,STATE device status |
        awk -F: '$2 == "wifi" && $3 == "connected" {print $1}'
    )

    if [ "${#interfaces[@]}" -ne 1 ]; then
        echo "ERROR: Expected exactly one connected Wi-Fi adapter." >&2
        echo "       Found ${#interfaces[@]}. Connect to the robotics Wi-Fi and try again." >&2
        return 1
    fi

    wifi_if="${interfaces[0]}"

    mapfile -t addresses < <(
        ip -o -4 addr show dev "$wifi_if" scope global |
        awk '{split($4,a,"/"); print a[1]}'
    )

    if [ "${#addresses[@]}" -ne 1 ]; then
        echo "ERROR: Expected one IPv4 address on $wifi_if." >&2
        echo "       Found ${#addresses[@]}. Check the Wi-Fi connection." >&2
        return 1
    fi

    wifi_ip="${addresses[0]}"
    if [[ ! "$wifi_ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "ERROR: Invalid wireless IPv4 address: $wifi_ip" >&2
        return 1
    fi

    cache_dir="$HOME/.cache/jmu_tb4"
    mkdir -p "$cache_dir" || return 1
    profile="$cache_dir/fastdds-wifi-${wifi_ip}.xml"

    # Write atomically: several terminals may be initialized concurrently.
    temporary=$(mktemp "$cache_dir/.fastdds-wifi.XXXXXX") || return 1
    if ! sed "s/@WIFI_IP@/$wifi_ip/g" "$PHYSICAL_FASTDDS_TEMPLATE" > "$temporary" ||
       ! mv -f -- "$temporary" "$profile"; then
        rm -f -- "$temporary"
        echo "ERROR: Could not generate the physical Fast DDS profile." >&2
        return 1
    fi

    # Only the resulting filename goes to stdout (used in command substitution).
    printf '%s\n' "$profile"
}

# Safe, unselected state: do not perform subnet-wide discovery.
# Keep the physical-fleet domain as the neutral default, but do not
# configure a discovery server until a robot is explicitly selected.
_jmu_tb4_clear()
{
    export ROS_DOMAIN_ID="$PHYSICAL_ROS_DOMAIN_ID"
    unset ROBOT_NAMESPACE
    unset ROS_DISCOVERY_SERVER
    unset ROS_SUPER_CLIENT
    unset ROS_STATIC_PEERS
    unset FASTRTPS_DEFAULT_PROFILES_FILE
    unset FASTDDS_DEFAULT_PROFILES_FILE
    export ROS_AUTOMATIC_DISCOVERY_RANGE=LOCALHOST
    _jmu_tb4_active_selection=""
}

# Apply a selection to the CURRENT shell.
_jmu_tb4_apply()
{
    local selection="$1"
    local discovery_server wifi_profile

    if [[ "$selection" =~ ^[Ss]$ ]]; then
        if [ ! -r "$SIM_FASTDDS_PROFILE" ]; then
            echo "ERROR: Simulator Fast DDS profile is not readable:" >&2
            echo "       $SIM_FASTDDS_PROFILE" >&2
            return 1
        fi

        export ROS_DOMAIN_ID="$SIM_ROS_DOMAIN_ID"
        export ROBOT_NAMESPACE="$SIM_NAMESPACE"

        # Simulator DDS discovery is intentionally restricted to this host.
        # SYSTEM_DEFAULT prevents rmw_fastrtps from installing the Jazzy
        # LOCALHOST configuration with its hard-coded 32-peer range.
        unset ROS_DISCOVERY_SERVER
        unset ROS_SUPER_CLIENT
        unset ROS_STATIC_PEERS
        export ROS_AUTOMATIC_DISCOVERY_RANGE=SYSTEM_DEFAULT
        export FASTRTPS_DEFAULT_PROFILES_FILE="$SIM_FASTDDS_PROFILE"

        # Fast DDS 2.14 uses FASTRTPS_DEFAULT_PROFILES_FILE.  Clear the
        # newer variable as a precaution against a conflicting environment.
        unset FASTDDS_DEFAULT_PROFILES_FILE
        _jmu_tb4_active_selection="S"
        return 0
    fi

    if [ "$selection" = "ALL" ]; then
        if ! discovery_server="$(_jmu_tb4_discovery_server_for ALL)"; then
            return 1
        fi

        if ! wifi_profile="$(_jmu_tb4_generate_wifi_profile)"; then
            return 1
        fi

        # Fleet mode intentionally has no single robot namespace.
        export ROS_DOMAIN_ID="$PHYSICAL_ROS_DOMAIN_ID"
        unset ROBOT_NAMESPACE
        unset ROS_STATIC_PEERS
        export FASTRTPS_DEFAULT_PROFILES_FILE="$wifi_profile"
        unset FASTDDS_DEFAULT_PROFILES_FILE
        export ROS_DISCOVERY_SERVER="$discovery_server"
        export ROS_SUPER_CLIENT=TRUE
        unset ROS_AUTOMATIC_DISCOVERY_RANGE
        _jmu_tb4_active_selection="$selection"
        return 0
    fi

    if _jmu_tb4_is_physical_robot "$selection"; then
        if ! discovery_server="$(_jmu_tb4_discovery_server_for "$selection")"; then
            return 1
        fi

        if ! wifi_profile="$(_jmu_tb4_generate_wifi_profile)"; then
            return 1
        fi

        export ROS_DOMAIN_ID="$PHYSICAL_ROS_DOMAIN_ID"
        export ROBOT_NAMESPACE="/robot${selection}"
        unset ROS_STATIC_PEERS
        export FASTRTPS_DEFAULT_PROFILES_FILE="$wifi_profile"
        unset FASTDDS_DEFAULT_PROFILES_FILE
        export ROS_DISCOVERY_SERVER="$discovery_server"
        export ROS_SUPER_CLIENT=TRUE
        unset ROS_AUTOMATIC_DISCOVERY_RANGE
        _jmu_tb4_active_selection="$selection"
        return 0
    fi

    return 1
}

_jmu_tb4_print_status()
{
    local selection

    echo
    echo "------------------------------------------------------------"
    echo "JMU CS354 TurtleBot Environment"
    echo
    echo "  ROS domain:  ${ROS_DOMAIN_ID:-<unset>}"
    echo

    if [ -z "${_jmu_tb4_active_selection:-}" ]; then
        echo "  No robot environment is active in this terminal."
        echo
        echo "Run 'tb4-select' to select:"
        echo "  S                 Simulator ($SIM_NAMESPACE)"
        if [ "${#PHYSICAL_ROBOTS[@]}" -gt 0 ]; then
            echo "  ${PHYSICAL_ROBOTS[*]}   Physical TurtleBot(s)"
        else
            echo "  No physical TurtleBots are currently configured."
        fi
        echo "------------------------------------------------------------"
        echo
        return 1
    fi

    selection="$_jmu_tb4_active_selection"

    if [[ "$selection" =~ ^[Ss]$ ]]; then
        echo "  Mode:       Simulator"
        echo "  Namespace:  $ROBOT_NAMESPACE"
        echo "  Discovery:  localhost-only Fast DDS profile"
        echo "  DDS profile: ${FASTRTPS_DEFAULT_PROFILES_FILE:-<unset>}"
        if [ "${ROS_DOMAIN_ID:-}" != "$SIM_ROS_DOMAIN_ID" ]; then
            echo "  WARNING: expected simulator ROS_DOMAIN_ID=$SIM_ROS_DOMAIN_ID"
        fi
        echo
        echo "Run 'tb4-select' to change environments."
    elif [ "$selection" = "ALL" ]; then
        echo "  Mode:       Fleet / all robots"
        echo "  Robots:     ${PHYSICAL_ROBOTS[*]}"
        echo "  Namespace:  <none; multi-robot mode>"
        echo "  Discovery:  Fast DDS discovery servers"
        echo "  Transport:  Wi-Fi UDP + shared memory"
        echo "  DDS profile: ${FASTRTPS_DEFAULT_PROFILES_FILE:-<unset>}"
        if [ "${ROS_DOMAIN_ID:-}" != "$PHYSICAL_ROS_DOMAIN_ID" ]; then
            echo "  WARNING: expected physical ROS_DOMAIN_ID=$PHYSICAL_ROS_DOMAIN_ID"
        fi
        echo
        echo "Run 'tb4-select' to change environments."
    elif _jmu_tb4_is_physical_robot "$selection"; then
        echo "  Mode:       Physical Robot"
        echo "  Robot:      $selection"
        echo "  Host:       tb${selection}.cs.jmu.edu"
        echo "  Namespace:  $ROBOT_NAMESPACE"
        echo "  Discovery:  Fast DDS discovery server"
        echo "  Transport:  Wi-Fi UDP + shared memory"
        echo "  DDS profile: ${FASTRTPS_DEFAULT_PROFILES_FILE:-<unset>}"
        if [ "${ROS_DOMAIN_ID:-}" != "$PHYSICAL_ROS_DOMAIN_ID" ]; then
            echo "  WARNING: expected physical ROS_DOMAIN_ID=$PHYSICAL_ROS_DOMAIN_ID"
        fi
        echo
        echo "Run 'tb4-select' to change environments."
    else
        echo "  WARNING: Invalid saved configuration."
        echo
        echo "Run 'tb4-select' to select an environment."
    fi

    echo "------------------------------------------------------------"
    echo
}

tb4-status()
{
    _jmu_tb4_print_status
}

_jmu_tb4_list_robots()
{
    local robot

    echo "Configured physical TurtleBots:"
    for robot in "${PHYSICAL_ROBOTS[@]}"; do
        echo "  $robot    tb${robot}.cs.jmu.edu"
    done
}

_jmu_tb4_commit_selection()
{
    local selection="$1"

    # Stage the saved selection before applying anything to this terminal.
    # A disconnected Wi-Fi adapter or unreadable template must not save a
    # failed physical selection or change the previous ROS environment.
    local pending
    mkdir -p "$_JMU_TB4_CONFIG_DIR" || return 1
    pending=$(mktemp "$_JMU_TB4_CONFIG_DIR/.selection.XXXXXX") || return 1
    if ! printf '%s\n' "$selection" > "$pending" ||
       ! _jmu_tb4_apply "$selection"; then
        rm -f -- "$pending"
        return 1
    fi
    if ! mv -f -- "$pending" "$_JMU_TB4_SELECTION_FILE"; then
        rm -f -- "$pending"
        echo "ERROR: Could not save the selection; clearing this terminal's ROS settings." >&2
        _jmu_tb4_clear
        return 1
    fi
    _jmu_tb4_saved_selection="$selection"

    # Simulator and physical-robot modes use different ROS domains.
    # Stop any ROS CLI daemon for either domain so a later ros2 command
    # cannot reconnect to a daemon retaining stale discovery settings.
    ROS_DOMAIN_ID="$PHYSICAL_ROS_DOMAIN_ID" ros2 daemon stop >/dev/null 2>&1 || true
    ROS_DOMAIN_ID="$SIM_ROS_DOMAIN_ID" ros2 daemon stop >/dev/null 2>&1 || true
}

_jmu_tb4_print_selection_confirmation()
{
    local selection="$1"

    echo
    echo "============================================================"

    if [ "$selection" = "S" ]; then
        echo " This terminal is now configured for the SIMULATOR."
        echo
        echo " Namespace: $ROBOT_NAMESPACE"
    elif [ "$selection" = "ALL" ]; then
        echo " This terminal is now configured for ALL PHYSICAL ROBOTS."
        echo
        echo " Robots:    ${PHYSICAL_ROBOTS[*]}"
        echo " Namespace: <none; multi-robot mode>"
    else
        echo " This terminal is now configured for ROBOT $selection."
        echo
        echo " Host:      tb${selection}.cs.jmu.edu"
        echo " Namespace: $ROBOT_NAMESPACE"
    fi

    echo
    echo " DDS profile: ${FASTRTPS_DEFAULT_PROFILES_FILE:-<unset>}"
    echo
    echo " New terminals will automatically use this configuration."
    echo "============================================================"
    echo
}

tb4-select()
{
    local answer
    local selection
    local robot
    local robot_choices

    # Script/admin forms. These intentionally bypass the interactive safety
    # prompt so they can be used from automation after sourcing this file.
    if [ "$#" -gt 0 ]; then
        if [ "$#" -ne 1 ]; then
            echo "Usage: tb4-select [S|ROBOT_NUMBER|--all|--list]" >&2
            return 2
        fi

        case "$1" in
            --list|-l)
                _jmu_tb4_list_robots
                return 0
                ;;
            --all|all|ALL)
                selection="ALL"
                ;;
            S|s|--sim)
                selection="S"
                ;;
            *)
                if _jmu_tb4_is_physical_robot "$1"; then
                    selection="$1"
                else
                    echo "Invalid TurtleBot selection: $1" >&2
                    echo "Configured robots: ${PHYSICAL_ROBOTS[*]}" >&2
                    return 2
                fi
                ;;
        esac

        if ! _jmu_tb4_commit_selection "$selection"; then
            echo "ERROR: Could not apply TurtleBot configuration." >&2
            return 1
        fi

        _jmu_tb4_print_selection_confirmation "$selection"
        return 0
    fi

    robot_choices="$(_jmu_tb4_robot_choices)"

    echo
    echo "============================================================"
    echo " JMU TurtleBot 4 Environment Selection"
    echo "============================================================"
    echo
    echo "IMPORTANT:"
    echo
    echo "Before changing the ROS environment:"
    echo
    echo "  1. Close all OTHER terminal windows and tabs."
    echo "  2. Stop any running ROS 2 programs."
    echo "  3. Stop RViz and Gazebo if they are running."
    echo
    echo "Already-running processes cannot receive the new environment."
    echo
    read -r -p "Type YES when you have done this: " answer

    if [ "$answer" != "YES" ]; then
        echo
        echo "No changes were made."
        echo
        return 1
    fi

    echo
    echo "Select the environment:"
    echo
    echo "    S     Simulator ($SIM_NAMESPACE)"
    for robot in "${PHYSICAL_ROBOTS[@]}"; do
        echo "    $robot     TurtleBot $robot"
    done
    echo

    while true; do
        if [ -n "$robot_choices" ]; then
            read -r -p "Selection [S,${robot_choices}]: " selection
        else
            read -r -p "Selection [S]: " selection
        fi

        if [[ "$selection" =~ ^[Ss]$ ]]; then
            selection="S"
            break
        fi

        if _jmu_tb4_is_physical_robot "$selection"; then
            break
        fi

        echo
        if [ -n "$robot_choices" ]; then
            echo "Invalid selection. Enter S or one of: ${PHYSICAL_ROBOTS[*]}."
        else
            echo "Invalid selection. Only S (simulator) is currently available."
        fi
        echo
    done

    if ! _jmu_tb4_commit_selection "$selection"; then
        echo
        echo "ERROR: Could not apply TurtleBot configuration."
        echo
        return 1
    fi

    _jmu_tb4_print_selection_confirmation "$selection"
}

# Convenience wrapper. ROBOT_NAMESPACE is a JMU environment variable;
# arbitrary ROS nodes do not automatically use it. This explicitly places
# teleop_twist_keyboard in the selected namespace, so its relative cmd_vel
# publisher resolves beneath the selected robot namespace.
tb4-teleop()
{
    if [ -z "${ROBOT_NAMESPACE:-}" ]; then
        if [ "${_jmu_tb4_active_selection:-}" = "ALL" ]; then
            echo "Fleet mode is selected; teleop requires one robot."
            echo "Run 'tb4-select ROBOT_NUMBER' first."
        else
            echo "No single TurtleBot environment is selected."
            echo "Run 'tb4-select' first."
        fi
        return 1
    fi

    ros2 run teleop_twist_keyboard teleop_twist_keyboard \
        --ros-args \
        -p stamped:=true \
        -r "__ns:=${ROBOT_NAMESPACE}"
}

# Require a single selected robot (simulated or physical) for helpers that
# operate on one robot-specific namespace.  Fleet mode intentionally has no
# ROBOT_NAMESPACE because it exposes multiple robots at once.
_jmu_tb4_require_single_robot()
{
    if [ -n "${ROBOT_NAMESPACE:-}" ]; then
        return 0
    fi

    if [ "${_jmu_tb4_active_selection:-}" = "ALL" ]; then
        echo "Fleet mode is selected; this command requires one robot."
        echo "Run 'tb4-select ROBOT_NUMBER' or 'tb4-select S' first."
    else
        echo "No single TurtleBot environment is selected."
        echo "Run 'tb4-select' first."
    fi
    return 1
}

# Echo a transform from the currently selected robot's TF tree.
#
# The caller uses ordinary, unqualified frame names such as odom, base_link,
# and rplidar_link.  The selected robot is determined by ROBOT_NAMESPACE.
# tf2_echo normally subscribes to absolute /tf and /tf_static; remap those to
# relative names so the node namespace selects /<robot>/tf and
# /<robot>/tf_static.
tb4-tf()
{
    _jmu_tb4_require_single_robot || return 1

    if [ "$#" -lt 2 ]; then
        echo "Usage: tb4-tf <target-frame> <source-frame> [tf2_echo options]"
        return 2
    fi

    ros2 run tf2_ros tf2_echo "$@" \
        --ros-args \
        -r "__ns:=${ROBOT_NAMESPACE}" \
        -r /tf:=tf \
        -r /tf_static:=tf_static
}

# Generate the standard tf2_tools frame graph for the currently selected
# robot.  Output files are written by view_frames in the current directory.
tb4-tf-tree()
{
    _jmu_tb4_require_single_robot || return 1

    ros2 run tf2_tools view_frames \
        --ros-args \
        -r "__ns:=${ROBOT_NAMESPACE}" \
        -r /tf:=tf \
        -r /tf_static:=tf_static
}

# Initialize every shell that sources this file.
if [ -r "$_JMU_TB4_SELECTION_FILE" ]; then
    _jmu_tb4_saved_selection=$(<"$_JMU_TB4_SELECTION_FILE")

    if ! _jmu_tb4_apply "$_jmu_tb4_saved_selection"; then
        _jmu_tb4_clear
    fi
else
    _jmu_tb4_clear
fi

# Keep noninteractive/script use quiet.
if [[ $- == *i* ]]; then
    _jmu_tb4_print_status
fi

