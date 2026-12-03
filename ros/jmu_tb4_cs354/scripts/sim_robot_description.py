#!/usr/bin/env python3
"""
Generate the stock TurtleBot 4 URDF and override simulator sensor rates and add a separate HD RGB camera.

This deliberately leaves /opt/ros untouched.  It runs the installed TurtleBot 4
xacro, parses the generated URDF, changes the Gazebo sensor update_rate values,
adds an RGB-only sensor alongside the stock RGBD sensor, and writes the
modified robot_description XML to stdout.
"""

import argparse
import copy
import math
import subprocess
import sys
import xml.etree.ElementTree as ET


def set_sensor_rate(root, sensor_name: str, rate: float) -> None:
    matches = [
        sensor for sensor in root.iter("sensor")
        if sensor.get("name") == sensor_name
    ]
    if len(matches) != 1:
        raise RuntimeError(
            f"Expected exactly one <sensor name='{sensor_name}'>, found {len(matches)}"
        )

    update_rate = matches[0].find("update_rate")
    if update_rate is None:
        raise RuntimeError(
            f"Sensor '{sensor_name}' has no <update_rate> element"
        )

    update_rate.text = f"{rate:g}"


def add_hd_camera(root, width: int, height: int, rate: float,
                  hfov: float) -> None:
    """Clone the RGB optics and mount without changing the preview/depth sensor."""
    if width <= 0 or height <= 0 or not math.isfinite(rate) or rate <= 0:
        raise ValueError("HD camera width, height and rate must be positive")
    if not math.isfinite(hfov) or not 0 < hfov < math.pi:
        raise ValueError("HD camera horizontal FOV must be between 0 and pi radians")

    matches = [
        (parent, sensor)
        for parent in root.iter()
        for sensor in parent.findall("sensor")
        if sensor.get("name") == "rgbd_camera"
    ]
    if len(matches) != 1:
        raise RuntimeError(f"Expected exactly one RGBD sensor; found {len(matches)}")
    if any(sensor.get("name") == "rgb_camera_hd" for sensor in root.iter("sensor")):
        raise RuntimeError("HD camera already exists")

    parent, source = matches[0]
    hd = copy.deepcopy(source)
    hd.set("name", "rgb_camera_hd")
    hd.set("type", "camera")
    camera = hd.find("camera")
    if camera is None:
        raise RuntimeError("Stock RGBD sensor is missing its camera block")

    # Keep the source mount/pose, clip planes and frame identifier. The new
    # sensor must use its own scoped Gazebo image and camera_info topics.
    for owner, tag in ((hd, "topic"), (camera, "camera_info_topic"),
                       (camera, "depth_camera"), (hd, "depth_camera")):
        for child in owner.findall(tag):
            owner.remove(child)

    for path, value in (
        ("update_rate", f"{rate:g}"),
        ("camera/horizontal_fov", f"{hfov:g}"),
        ("camera/image/width", str(width)),
        ("camera/image/height", str(height)),
    ):
        field = hd.find(path)
        if field is None:
            raise RuntimeError(f"Stock RGBD sensor is missing {path}")
        field.text = value

    # Avoid carrying fixed projection/calibration values from a differently
    # sized source image. Gazebo derives its own CameraInfo from these optics.
    lens = camera.find("lens")
    if lens is not None:
        for tag in ("intrinsics", "projection"):
            for child in lens.findall(tag):
                lens.remove(child)

    parent.append(hd)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--xacro", required=True)
    parser.add_argument("--namespace", required=True)
    parser.add_argument("--lidar-rate", type=float, default=8.0)
    parser.add_argument("--camera-rate", type=float, default=10.0)
    parser.add_argument("--hd-camera-width", type=int, default=1024)
    parser.add_argument("--hd-camera-height", type=int, default=576)
    parser.add_argument("--hd-camera-rate", type=float, default=8.0)
    parser.add_argument("--hd-camera-hfov", type=float, default=1.25)
    parser.add_argument("--hd-camera-enabled", choices=["true", "false"], default="true")
    args = parser.parse_args()

    cmd = [
        "xacro",
        args.xacro,
        "gazebo:=ignition",
        f"namespace:={args.namespace}",
    ]

    result = subprocess.run(
        cmd,
        check=True,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )

    root = ET.fromstring(result.stdout)
    set_sensor_rate(root, "rplidar", args.lidar_rate)
    set_sensor_rate(root, "rgbd_camera", args.camera_rate)

    if args.hd_camera_enabled == "true":
        add_hd_camera(root, args.hd_camera_width, args.hd_camera_height,
                      args.hd_camera_rate, args.hd_camera_hfov)

    sys.stdout.write(ET.tostring(root, encoding="unicode"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
