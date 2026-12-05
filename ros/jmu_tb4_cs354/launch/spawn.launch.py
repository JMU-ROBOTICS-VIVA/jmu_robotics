# Copyright 2021 Clearpath Robotics, Inc.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# @author Roni Kreinin (rkreinin@clearpathrobotics.com)

from ament_index_python.packages import get_package_share_directory

from irobot_create_common_bringup.namespace import GetNamespacedName
from irobot_create_common_bringup.offset import OffsetParser, RotationalOffsetX, RotationalOffsetY
from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument, GroupAction, IncludeLaunchDescription, TimerAction
from launch.conditions import IfCondition
from launch.launch_description_sources import PythonLaunchDescriptionSource
from launch.substitutions import (
    EnvironmentVariable,
    LaunchConfiguration,
    PathJoinSubstitution,
    PythonExpression,
)

from launch_ros.actions import Node, PushRosNamespace, SetRemap
from nav2_common.launch import RewrittenYaml

ARGUMENTS = [
    DeclareLaunchArgument('rviz', default_value='false',
                          choices=['true', 'false'],
                          description='Start rviz.'),
    DeclareLaunchArgument('use_sim_time', default_value='true',
                          choices=['true', 'false'],
                          description='use_sim_time'),
    DeclareLaunchArgument('model', default_value='standard',
                          choices=['standard', 'lite'],
                          description='Turtlebot4 Model'),
    DeclareLaunchArgument('namespace', default_value=EnvironmentVariable(
                                                    'ROBOT_NAMESPACE',
                                                    default_value='/robotsim1'),
                          description='Robot namespace'),
    DeclareLaunchArgument('localization', default_value='false',
                          choices=['true', 'false'],
                          description='Whether to launch localization'),
    DeclareLaunchArgument('slam', default_value='false',
                          choices=['true', 'false'],
                          description='Whether to launch SLAM'),
    DeclareLaunchArgument('nav2', default_value='false',
                          choices=['true', 'false'],
                          description='Whether to launch Nav2'),
    DeclareLaunchArgument( 'world', default_value='warehouse',
                          description='Gazebo world name'),
    DeclareLaunchArgument('lidar_rate', default_value='8.0',
                          description='Simulated RPLIDAR update rate in Hz'),
    DeclareLaunchArgument('camera_rate', default_value='10.0',
                          description='Simulated RGBD camera update rate in Hz'),
    DeclareLaunchArgument('rviz_delay', default_value='8.0',
                          description='Delay before starting RViz, in seconds'),
]
for pose_element in ['x', 'y', 'z', 'yaw']:
    ARGUMENTS.append(DeclareLaunchArgument(pose_element, default_value='0.0',
                     description=f'{pose_element} component of the robot pose.'))


def generate_launch_description():
    # Directories
    pkg_turtlebot4_gz_bringup = get_package_share_directory(
        'turtlebot4_gz_bringup')
    pkg_turtlebot4_description = get_package_share_directory(
        'turtlebot4_description')
    pkg_jmu_tb4 = get_package_share_directory('jmu_tb4_cs354')
    pkg_turtlebot4_navigation = get_package_share_directory(
        'turtlebot4_navigation')
    pkg_irobot_create_common_bringup = get_package_share_directory(
        'irobot_create_common_bringup')
    pkg_irobot_create_gz_bringup = get_package_share_directory(
        'irobot_create_gz_bringup')

    # Paths
    turtlebot4_ros_gz_bridge_launch = PathJoinSubstitution(
        [pkg_jmu_tb4, 'launch', 'ros_gz_bridge_sim.launch.py'])
    rviz_launch = PathJoinSubstitution(
        [pkg_jmu_tb4, 'launch', 'rviz.launch.py'])
    turtlebot4_node_launch = PathJoinSubstitution(
        [pkg_turtlebot4_gz_bringup, 'launch', 'turtlebot4_nodes.launch.py'])
    create3_nodes_launch = PathJoinSubstitution(
        [pkg_irobot_create_common_bringup, 'launch', 'create3_nodes.launch.py'])
    create3_gz_nodes_launch = PathJoinSubstitution(
        [pkg_irobot_create_gz_bringup, 'launch', 'create3_gz_nodes.launch.py'])
    robot_description_launch = PathJoinSubstitution(
        [pkg_jmu_tb4, 'launch', 'robot_description_sim.launch.py'])
    dock_description_launch = PathJoinSubstitution(
        [pkg_irobot_create_common_bringup, 'launch', 'dock_description.launch.py'])
    localization_launch = PathJoinSubstitution(
        [pkg_turtlebot4_navigation, 'launch', 'localization.launch.py'])
    slam_launch = PathJoinSubstitution(
        [pkg_turtlebot4_navigation, 'launch', 'slam.launch.py'])
    # Route Nav2 through the JMU wrapper so the scoped DDS mitigation is
    # shared by simulated and physical navigation. Localization and SLAM
    # continue to use the original TurtleBot4 launch files.
    nav2_launch = PathJoinSubstitution(
        [pkg_jmu_tb4, 'launch', 'nav2.launch.py'])

    # Parameters
    param_file_cmd = DeclareLaunchArgument(
        'param_file',
        default_value=PathJoinSubstitution(
            [pkg_turtlebot4_gz_bringup, 'config', 'turtlebot4_node.yaml']),
        description='Turtlebot4 Robot param file')

    map_cmd = DeclareLaunchArgument(
        'map',
        default_value=PathJoinSubstitution([pkg_turtlebot4_navigation,
        'maps',
        'warehouse.yaml'
        ]),
        description='Full path to localization map YAML file'
    )

    # Launch configurations
    # The shell intentionally exposes an absolute ROS namespace such as
    # /robotsim1.  The upstream TurtleBot/Create 3 Gazebo launch code also
    # reuses this value while constructing Gazebo model/topic names, where a
    # leading slash produces malformed paths such as /model//robotsim1/... .
    # Strip leading/trailing slashes internally. PushRosNamespace still
    # resolves the ROS graph under the expected absolute /robotsim1 namespace.
    namespace = PythonExpression([
        "'", LaunchConfiguration('namespace'), "'.strip('/')"
    ])
    use_sim_time = LaunchConfiguration('use_sim_time')

    world = LaunchConfiguration('world') # kpmadd
    x, y, z = LaunchConfiguration('x'), LaunchConfiguration('y'), LaunchConfiguration('z')
    yaw = LaunchConfiguration('yaw')
    turtlebot4_node_yaml_file = LaunchConfiguration('param_file')

    # AMCL normally waits for an RViz /initialpose message. In simulation we
    # already know the exact spawn pose, so initialize AMCL from the same x, y,
    # and yaw arguments used to place the robot in Gazebo.
    localization_params = PathJoinSubstitution([
        pkg_turtlebot4_navigation,
        'config',
        'localization.yaml',
    ])
    configured_localization_params = RewrittenYaml(
        source_file=localization_params,
        param_rewrites={
            'amcl.ros__parameters.set_initial_pose': 'true',
            'amcl.ros__parameters.initial_pose.x': x,
            'amcl.ros__parameters.initial_pose.y': y,
            'amcl.ros__parameters.initial_pose.z': '0.0',
            'amcl.ros__parameters.initial_pose.yaw': yaw,
        },
        convert_types=True,
    )

    robot_name = GetNamespacedName(namespace, 'turtlebot4')
    dock_name = GetNamespacedName(namespace, 'standard_dock')


    spawn_robot_group_action = GroupAction([
        PushRosNamespace(namespace),

        # tf2 uses absolute /tf and /tf_static by default. Remap those names
        # to relative names so the selected robot namespace is applied.
        SetRemap(src='/tf', dst='tf'),
        SetRemap(src='/tf_static', dst='tf_static'),

        # Robot description
        IncludeLaunchDescription(
            PythonLaunchDescriptionSource([robot_description_launch]),
            launch_arguments=[
                ('model', LaunchConfiguration('model')),
                ('use_sim_time', LaunchConfiguration('use_sim_time')),
                ('namespace', namespace),
                ('lidar_rate', LaunchConfiguration('lidar_rate')),
                ('camera_rate', LaunchConfiguration('camera_rate')),
            ]
        ),

        # Dock description
        #IncludeLaunchDescription(
        #    PythonLaunchDescriptionSource([dock_description_launch]),
        #    # The robot starts docked
        #    launch_arguments={'gazebo': 'ignition'}.items(),
        #),

        # Spawn TurtleBot 4
        Node(
            package='ros_gz_sim',
            executable='create',
            arguments=['-name', robot_name,
                       '-x', x,
                       '-y', y,
                       '-z', z,
                       '-Y', yaw,
                       '-topic', 'robot_description'],
            output='screen'
        ),

        # Spawn Dock
        #Node(
        #    package='ros_gz_sim',
        #    executable='create',
        #    arguments=['-name', dock_name,
        #               '-x', x_dock,
        #               '-y', y_dock,
        #               '-z', z,
        #               '-Y', yaw_dock,
        #               '-topic', 'standard_dock_description'],
        #    output='screen',
        #),

        # ROS IGN bridge
        IncludeLaunchDescription(
            PythonLaunchDescriptionSource([turtlebot4_ros_gz_bridge_launch]),
            launch_arguments=[
                ('model', LaunchConfiguration('model')),
                ('robot_name', robot_name),
                ('dock_name', dock_name),
                ('namespace', namespace),
                ('world', world),
                ('use_sim_time', use_sim_time)]
        ),

        # TurtleBot 4 nodes
        IncludeLaunchDescription(
            PythonLaunchDescriptionSource([turtlebot4_node_launch]),
            launch_arguments=[('model', LaunchConfiguration('model')),
                              ('param_file', turtlebot4_node_yaml_file)]
        ),

        # Create 3 nodes
        IncludeLaunchDescription(
            PythonLaunchDescriptionSource([create3_nodes_launch]),
            launch_arguments=[
                ('namespace', namespace)
            ]
        ),

        # Create 3 Gazebo nodes
        IncludeLaunchDescription(
            PythonLaunchDescriptionSource([create3_gz_nodes_launch]),
            launch_arguments=[
                ('robot_name', robot_name),
                ('dock_name', dock_name),
            ]
        ),

        # RPLIDAR static transforms
        Node(
            name='rplidar_stf',
            package='tf2_ros',
            executable='static_transform_publisher',
            output='screen',
            arguments=[
                '0', '0', '0', '0', '0', '0.0',
                'rplidar_link', [robot_name, '/rplidar_link/rplidar']]
        ),

        # OAKD static transform
        # Required for pointcloud. See https://github.com/gazebosim/gz-sensors/issues/239
        Node(
            name='camera_stf',
            package='tf2_ros',
            executable='static_transform_publisher',
            output='screen',
            arguments=[
                '0', '0', '0',
                '1.5707', '-1.5707', '0',
                'oakd_rgb_camera_optical_frame',
                [robot_name, '/oakd_rgb_camera_frame/rgbd_camera']
            ]
        ),
    ])

    # Localization
    localization = IncludeLaunchDescription(
        PythonLaunchDescriptionSource([localization_launch]),
        launch_arguments=[
            ('namespace', namespace),
            ('use_sim_time', use_sim_time),
            ('map', LaunchConfiguration('map')),
            ('params', configured_localization_params),
        ],
        condition=IfCondition(LaunchConfiguration('localization'))
    )

    # SLAM
    slam = IncludeLaunchDescription(
        PythonLaunchDescriptionSource([slam_launch]),
        launch_arguments=[
            ('namespace', namespace),
            ('use_sim_time', use_sim_time)
        ],
        condition=IfCondition(LaunchConfiguration('slam'))
    )

    # Nav2
    nav2 = IncludeLaunchDescription(
        PythonLaunchDescriptionSource([nav2_launch]),
        launch_arguments=[
            ('namespace', namespace),
            ('use_sim_time', use_sim_time)
        ],
        condition=IfCondition(LaunchConfiguration('nav2'))
    )

    # RViz
    rviz = IncludeLaunchDescription(
        PythonLaunchDescriptionSource([rviz_launch]),
        launch_arguments=[
            ('namespace', namespace),
            ('use_sim_time', use_sim_time)],
        condition=IfCondition(LaunchConfiguration('rviz')),
    )

    # Delay RViz slightly so Gazebo and the simulated sensors have time to
    # initialize before RViz begins subscribing.  This also avoids competing
    # with Gazebo for CPU/GPU resources during the heaviest part of startup.
    delayed_rviz = TimerAction(
        period=LaunchConfiguration('rviz_delay'),
        actions=[rviz],
    )

    # Define LaunchDescription variable
    ld = LaunchDescription(ARGUMENTS)
    ld.add_action(param_file_cmd)
    ld.add_action(spawn_robot_group_action)
    ld.add_action(map_cmd)
    ld.add_action(localization)
    ld.add_action(slam)
    ld.add_action(nav2)
    ld.add_action(delayed_rviz)

    return ld
