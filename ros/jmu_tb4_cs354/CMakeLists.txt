cmake_minimum_required(VERSION 3.8)
project(jmu_tb4_cs354)

find_package(ament_cmake REQUIRED)

install(
  PROGRAMS scripts/transform_point.py
  DESTINATION lib/${PROJECT_NAME}
  RENAME transform_point
)

install(
  PROGRAMS scripts/sim_robot_description.py
  DESTINATION share/${PROJECT_NAME}/scripts
)

install(PROGRAMS
  scripts/save_map.sh
  DESTINATION lib/${PROJECT_NAME}
)

install(
  DIRECTORY launch rviz gui
  DESTINATION share/${PROJECT_NAME}
)

install(
  DIRECTORY config
  DESTINATION share/${PROJECT_NAME}
)

ament_package()
