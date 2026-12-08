"""JMU CS354 entry point for TurtleBot4 Nav2 on real and simulated robots.

Default: do not run Nav2 as a Fast DDS Discovery Server Super Client.
Keep the caller's discovery server list, domain, RMW, and other launch
environment intact. This is a mitigation for intermittent service response
timeouts (rmw_fastrtps #842), not a middleware bug fix.

The underlying TurtleBot4 launch retains its remappings, parameters, namespace,
and non-composed Nav2 configuration. Localization and RViz are independent.
"""

from ament_index_python.packages import get_package_share_directory
from launch import LaunchDescription
from launch.actions import (
    DeclareLaunchArgument,
    GroupAction,
    IncludeLaunchDescription,
    LogInfo,
    SetLaunchConfiguration,
    UnsetEnvironmentVariable,
)
from launch.conditions import IfCondition, UnlessCondition
from launch.launch_description_sources import PythonLaunchDescriptionSource
from launch.substitutions import EnvironmentVariable, LaunchConfiguration, PathJoinSubstitution


from nav2_common.launch import RewrittenYaml


def generate_launch_description():
    upstream = get_package_share_directory('turtlebot4_navigation')
    local = get_package_share_directory('jmu_tb4_cs354')
    disable_super_client = LaunchConfiguration('disable_super_client')

    return LaunchDescription([
        DeclareLaunchArgument(
            'namespace',
            default_value=EnvironmentVariable('ROBOT_NAMESPACE', default_value=''),
            description='Robot namespace',
        ),
        DeclareLaunchArgument(
            'use_sim_time', default_value='false', choices=['true', 'false'],
            description='Use simulation time',
        ),
        DeclareLaunchArgument(
            'params_file',
            default_value=PathJoinSubstitution([local, 'config', 'nav2.yaml']),
            description='Nav2 parameter YAML',
        ),
        DeclareLaunchArgument(
            'disable_super_client', default_value='true', choices=['true', 'false'],
            description='Unset ROS_SUPER_CLIENT for Nav2; false inherits the caller environment',
        ),

        # The scope prevents the environment change from leaking into other
        # included launches, including RViz, SLAM, and localization.
        GroupAction(
            scoped=True,
            forwarding=True,
            actions=[
                LogInfo(
                    msg='CS354: unsetting ROS_SUPER_CLIENT for Nav2 only',
                    condition=IfCondition(disable_super_client),
                ),
                UnsetEnvironmentVariable(
                    name='ROS_SUPER_CLIENT',
                    condition=IfCondition(disable_super_client),
                ),
                # Physical LiDAR returns can fall below odom Z=0.
                # Preserve the simulator configuration unchanged.
                LogInfo(
                    msg='CS354: applying physical LiDAR height overrides (-0.25 m)',
                    condition=UnlessCondition(LaunchConfiguration('use_sim_time')),
                ),
                SetLaunchConfiguration(
                    'params_file',
                    RewrittenYaml(
                        source_file=LaunchConfiguration('params_file'),
                        param_rewrites={
                            'local_costmap.local_costmap.ros__parameters.voxel_layer.origin_z': '-0.25',
                            'local_costmap.local_costmap.ros__parameters.voxel_layer.min_obstacle_height': '-0.25',
                            'local_costmap.local_costmap.ros__parameters.voxel_layer.scan.min_obstacle_height': '-0.25',
                        },
                        convert_types=True,
                    ),
                    condition=UnlessCondition(LaunchConfiguration('use_sim_time')),
                ),
                IncludeLaunchDescription(
                    PythonLaunchDescriptionSource(
                        PathJoinSubstitution([upstream, 'launch', 'nav2.launch.py'])),
                    launch_arguments={
                        'namespace': LaunchConfiguration('namespace'),
                        'use_sim_time': LaunchConfiguration('use_sim_time'),
                        'params_file': LaunchConfiguration('params_file'),
                    }.items(),
                ),
            ],
        ),
    ])
