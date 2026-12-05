"""Course SLAM entry point for the selected TurtleBot4, with optional RViz."""

from pathlib import Path

from ament_index_python.packages import get_package_share_directory
from launch import LaunchDescription
from launch.actions import (
    DeclareLaunchArgument, GroupAction, IncludeLaunchDescription,
    LogInfo, OpaqueFunction,
)
from launch.launch_description_sources import PythonLaunchDescriptionSource
from launch.substitutions import EnvironmentVariable, LaunchConfiguration
from launch_ros.actions import Node, PushRosNamespace, SetRemap


def _setup(context):
    def value(name):
        return LaunchConfiguration(name).perform(context)

    ns = '/' + value('namespace').strip('/')
    if ns == '/':
        raise RuntimeError('Select a robot or supply namespace:=/robotN.')

    upstream = Path(get_package_share_directory('turtlebot4_navigation'))
    params = Path(value('params')).expanduser().resolve()
    if not params.is_file():
        raise RuntimeError(f'SLAM parameter file not found: {params}')

    raw_scan = ns + '/scan'
    requested_scan = value('scan_topic').strip()
    if not requested_scan:
        raise RuntimeError('scan_topic must not be empty.')
    scan = requested_scan if requested_scan.startswith('/') else ns + '/' + requested_scan
    if not scan.startswith(ns + '/'):
        raise RuntimeError('scan_topic must belong to the selected robot namespace.')

    slam_actions = [
        LogInfo(msg=f'CS354 SLAM: namespace={ns}, scan={scan}, sync={value("sync")}'),
    ]
    # The upstream TB4 launcher rewrites scan_topic to /<namespace>/scan.
    # Override it only for the SLAM group, if an external relay is requested.
    # All other subscribers, including Nav2, continue using the raw scan.
    if scan != raw_scan:
        slam_actions.append(SetRemap(src=raw_scan, dst=scan))
    slam_actions.append(
        IncludeLaunchDescription(
            PythonLaunchDescriptionSource(str(upstream / 'launch' / 'slam.launch.py')),
            launch_arguments={
                'namespace': ns,
                'use_sim_time': value('use_sim_time'),
                'sync': value('sync'),
                'params': str(params),
                'autostart': 'true',
                'use_lifecycle_manager': 'false',
            }.items(),
        )
    )
    actions = [GroupAction(scoped=True, actions=slam_actions)]

    if value('rviz') == 'true':
        config = Path(value('rviz_config')).expanduser().resolve()
        if not config.is_file():
            raise RuntimeError(f'SLAM RViz file not found: {config}')
        actions.append(GroupAction(scoped=True, actions=[
            PushRosNamespace(ns),
            Node(
                package='rviz2',
                executable='rviz2',
                name='rviz_slam',
                arguments=['-d', str(config)],
                parameters=[{'use_sim_time': value('use_sim_time') == 'true'}],
                remappings=[('/tf', 'tf'), ('/tf_static', 'tf_static')],
                output='screen',
            ),
        ]))
    return actions


def generate_launch_description():
    jmu = Path(get_package_share_directory('jmu_tb4_cs354'))
    upstream = Path(get_package_share_directory('turtlebot4_navigation'))
    return LaunchDescription([
        DeclareLaunchArgument(
            'namespace', default_value=EnvironmentVariable('ROBOT_NAMESPACE', default_value=''),
            description='Selected physical or simulated robot namespace',
        ),
        DeclareLaunchArgument('use_sim_time', default_value='false', choices=['true', 'false']),
        DeclareLaunchArgument('sync', default_value='false', choices=['true', 'false'],
                              description='Use synchronous SLAM instead of online asynchronous SLAM'),
        DeclareLaunchArgument('params', default_value=str(upstream / 'config' / 'slam.yaml'),
                              description='SLAM Toolbox YAML, default is stock TurtleBot4'),
        DeclareLaunchArgument('scan_topic', default_value='scan',
                              description='Raw scan by default; optional external relayed scan in this robot namespace'),
        DeclareLaunchArgument('rviz', default_value='true', choices=['true', 'false']),
        DeclareLaunchArgument('rviz_config', default_value=str(jmu / 'rviz' / 'slam.rviz')),
        OpaqueFunction(function=_setup),
    ])
