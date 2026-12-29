import bpy
import math
import os

GLB = "/data/workspace/claw-workspace/projects/vigil-android/assets/vigil-human.glb"
PNG = "/data/workspace/claw-workspace/projects/vigil-android/assets/vigil-human-preview2.png"

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
bpy.ops.import_scene.gltf(filepath=GLB)

for obj in scene.objects:
    if obj.type == "MESH":
        obj.rotation_euler = (math.radians(90), 0, 0)

scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 180
scene.cycles.use_denoising = False
scene.render.resolution_x = 560
scene.render.resolution_y = 760
scene.render.film_transparent = False
scene.view_settings.view_transform = "Standard"
scene.view_settings.look = "None"

world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.0, 0.01, 0.006, 1.0)
world.node_tree.nodes["Background"].inputs[1].default_value = 0.06
scene.world = world

cam_data = bpy.data.cameras.new("Cam")
cam = bpy.data.objects.new("Cam", cam_data)
bpy.context.collection.objects.link(cam)
cam.location = (0.0, -4.3, -0.35)
cam.rotation_euler = (math.radians(90), 0, 0)
cam_data.lens = 72
scene.camera = cam


def area(name, loc, energy, size, color):
    data = bpy.data.lights.new(name, type="AREA")
    data.energy = energy
    data.size = size
    data.color = color
    obj = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(obj)
    obj.location = loc
    direction = (0.0, 0.0, -0.1)
    obj.rotation_euler = (math.radians(90), 0, 0)
    return obj


area("Key", (1.5, -2.6, 1.2), 70, 2.0, (0.95, 1.0, 0.97))
area("Rim", (-1.8, -1.0, 0.6), 42, 1.8, (0.55, 1.0, 0.78))
area("Fill", (-1.2, -2.2, -0.6), 30, 1.8, (0.85, 1.0, 0.95))
area("Under", (0.5, -2.0, -1.6), 18, 1.4, (0.28, 1.0, 0.58))

scene.render.filepath = PNG
bpy.ops.render.render(write_still=True)
print("PREVIEW_WRITTEN", PNG, os.path.getsize(PNG))
