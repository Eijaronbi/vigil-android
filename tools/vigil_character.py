import bpy
import math
import os

OUT_DIR = os.environ.get("CHAR_OUT", "/data/workspace/claw-workspace/projects/vigil-android/assets")
GLB_PATH = os.path.join(OUT_DIR, "vigil-character.glb")

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def make_mat(name, color, metallic=0.0, roughness=0.5, emission=None, strength=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if emission:
        bsdf.inputs["Emission Color"].default_value = (emission[0], emission[1], emission[2], 1.0)
        bsdf.inputs["Emission Strength"].default_value = strength
    return mat


SHELL = make_mat("VigilShell", (0.020, 0.050, 0.038), 0.85, 0.32)
SHELL_SOFT = make_mat("VigilShellSoft", (0.034, 0.075, 0.058), 0.65, 0.46)
BROW = make_mat("VigilBrow", (0.014, 0.036, 0.028), 0.30, 0.55)
GLOW = make_mat("VigilGlow", (0.20, 1.0, 0.50), 0.0, 0.35, (0.20, 1.0, 0.50), 2.0)
GLOW_SOFT = make_mat("VigilGlowSoft", (0.36, 0.96, 0.60), 0.0, 0.40, (0.36, 0.96, 0.60), 0.55)
EYE_WHITE = make_mat("VigilEyeWhite", (0.76, 0.87, 0.80), 0.05, 0.18, (0.08, 0.26, 0.16), 0.3)
LIPS = make_mat("VigilLips", (0.10, 0.26, 0.16), 0.1, 0.45, (0.06, 0.62, 0.24), 0.22)
DARK = make_mat("VigilDark", (0.005, 0.010, 0.009), 0.2, 0.62)


def uv_sphere(name, radius=1.0, segments=48, rings=32):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=segments, ring_count=rings, radius=radius)
    obj = bpy.context.object
    obj.name = name
    return obj


def smooth(obj):
    for poly in obj.data.polygons:
        poly.use_smooth = True


def assign(obj, mat):
    obj.data.materials.clear()
    obj.data.materials.append(mat)


root = bpy.data.objects.new("VigilRoot", None)
bpy.context.collection.objects.link(root)

head = uv_sphere("Head", 1.0, 64, 44)
for vert in head.data.vertices:
    x, y, z = vert.co
    x *= 0.80
    z *= 0.90
    y *= 0.80
    if z < -0.20 and y < -0.05:
        t = min(1.0, (-z - 0.20) / 0.70)
        x *= 1.0 - 0.38 * t
        y *= 1.0 - 0.08 * t
    if z > 0.38:
        x *= 1.04
    if y > 0.0:
        y *= 0.90
    vert.co = (x, y, z)
smooth(head)
assign(head, SHELL)
head.parent = root

head.shape_key_add(name="Basis")
mouth_open = head.shape_key_add(name="mouthOpen")
for i, vert in enumerate(head.data.vertices):
    x, y, z = vert.co
    if z < 0.02 and y < -0.36:
        t = min(1.0, (-z + 0.05) / 0.72)
        depth = max(0.0, (-y - 0.36) / 0.34)
        mouth_open.data[i].co = (x * (1.0 - 0.03 * t), y + 0.09 * depth * t, z - 0.16 * t)
mouth_open.value = 0.0

neck = uv_sphere("Neck", 1.0, 32, 24)
for vert in neck.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 0.32, y * 0.30, z * 0.60 + 0.02)
neck.location = (0.0, 0.02, -0.96)
smooth(neck)
assign(neck, SHELL_SOFT)
neck.parent = root

chest = uv_sphere("Chest", 1.0, 48, 32)
for vert in chest.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 1.34, y * 0.58, z * 0.82)
chest.location = (0.0, 0.10, -1.80)
smooth(chest)
assign(chest, SHELL)
chest.parent = root

shoulders = uv_sphere("Shoulders", 1.0, 40, 28)
for vert in shoulders.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 1.54, y * 0.52, z * 0.50)
shoulders.location = (0.0, 0.04, -1.52)
smooth(shoulders)
assign(shoulders, SHELL_SOFT)
shoulders.parent = root

eyes = []
pupils = []
brows = []
for side in (-1, 1):
    eye = uv_sphere("EyeL" if side < 0 else "EyeR", 0.175, 32, 24)
    for vert in eye.data.vertices:
        x, y, z = vert.co
        vert.co = (x, y * 0.80, z * 0.95)
    eye.location = (side * 0.27, -0.615, 0.16)
    smooth(eye)
    assign(eye, EYE_WHITE)
    eye.parent = root
    eyes.append(eye)

    iris = uv_sphere("IrisL" if side < 0 else "IrisR", 0.088, 24, 18)
    for vert in iris.data.vertices:
        x, y, z = vert.co
        vert.co = (x, y * 0.5, z)
    iris.location = (side * 0.27, -0.735, 0.16)
    smooth(iris)
    assign(iris, GLOW)
    iris.parent = root

    pupil = uv_sphere("PupilL" if side < 0 else "PupilR", 0.040, 20, 14)
    for vert in pupil.data.vertices:
        x, y, z = vert.co
        vert.co = (x, y * 0.5, z)
    pupil.location = (side * 0.27, -0.792, 0.16)
    smooth(pupil)
    assign(pupil, DARK)
    pupil.parent = root
    pupils.append(pupil)

    brow = uv_sphere("BrowL" if side < 0 else "BrowR", 1.0, 24, 16)
    for vert in brow.data.vertices:
        x, y, z = vert.co
        vert.co = (x * 0.23, y * 0.06, z * 0.042)
    brow.location = (side * 0.275, -0.650, 0.415)
    brow.rotation_euler = (0.0, side * math.radians(14), 0.0)
    smooth(brow)
    assign(brow, BROW)
    brow.parent = root
    brows.append(brow)

nose = uv_sphere("Nose", 1.0, 24, 18)
for vert in nose.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 0.095, y * 0.115, z * 0.175)
nose.location = (0.0, -0.720, 0.055)
smooth(nose)
assign(nose, SHELL_SOFT)
nose.parent = root

lips = uv_sphere("Lips", 1.0, 40, 26)
for vert in lips.data.vertices:
    x, y, z = vert.co
    taper = 1.0 - 0.20 * max(0.0, abs(z) / 0.050)
    vert.co = (x * 0.200, y * 0.048, z * 0.050 * taper)
lips.location = (0.0, -0.742, -0.235)
smooth(lips)
assign(lips, LIPS)
lips.parent = root

mouth = uv_sphere("Mouth", 1.0, 28, 20)
for vert in mouth.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 0.150, y * 0.030, z * 0.028)
mouth.location = (0.0, -0.757, -0.235)
smooth(mouth)
assign(mouth, DARK)
mouth.parent = root

crown = uv_sphere("Crown", 0.135, 32, 20)
crown.location = (0.0, 0.0, 1.155)
smooth(crown)
assign(crown, GLOW)
crown.parent = root

bpy.ops.mesh.primitive_torus_add(major_radius=0.52, minor_radius=0.011, major_segments=72, minor_segments=8, location=(0.0, 0.0, 1.005))
ring = bpy.context.object
ring.name = "HaloRing"
ring.rotation_euler = (math.radians(4), 0.0, 0.0)
assign(ring, GLOW)
ring.parent = root

bpy.ops.mesh.primitive_cylinder_add(vertices=32, radius=0.155, depth=0.05, location=(0.0, -0.50, -1.70))
socket = bpy.context.object
socket.name = "CoreSocket"
socket.rotation_euler = (math.radians(90), 0, 0)
assign(socket, DARK)
socket.parent = root

bpy.ops.mesh.primitive_cylinder_add(vertices=32, radius=0.095, depth=0.07, location=(0.0, -0.575, -1.70))
core = bpy.context.object
core.name = "ChestCore"
core.rotation_euler = (math.radians(90), 0, 0)
assign(core, GLOW)
core.parent = root

bpy.context.view_layer.update()

os.makedirs(OUT_DIR, exist_ok=True)
bpy.ops.export_scene.gltf(filepath=GLB_PATH, export_format="GLB", export_morph=True, export_apply=False, export_yup=True)

print("GLB_WRITTEN", GLB_PATH, os.path.getsize(GLB_PATH))
