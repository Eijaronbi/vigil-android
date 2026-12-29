import bpy
import bmesh
import math
import os
from mathutils import Vector

OUT_DIR = os.environ.get("CHAR_OUT", "/data/workspace/claw-workspace/projects/vigil-android/assets")
GLB_PATH = os.path.join(OUT_DIR, "vigil-human.glb")

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def make_mat(name, color, metallic=0.0, roughness=0.5, emission=None, strength=0.0, subsurface=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if "Subsurface Weight" in bsdf.inputs:
        bsdf.inputs["Subsurface Weight"].default_value = subsurface
        bsdf.inputs["Subsurface Radius"].default_value = (0.35, 0.16, 0.10)
    if emission:
        bsdf.inputs["Emission Color"].default_value = (emission[0], emission[1], emission[2], 1.0)
        bsdf.inputs["Emission Strength"].default_value = strength
    return mat


SKIN = make_mat("VigilSkin", (0.56, 0.35, 0.26), 0.0, 0.46, subsurface=0.18)
SKIN_DARK = make_mat("VigilSkinDeep", (0.26, 0.14, 0.11), 0.0, 0.54, subsurface=0.08)
LIP = make_mat("VigilLip", (0.40, 0.17, 0.15), 0.0, 0.40, subsurface=0.20)
HAIR = make_mat("VigilHair", (0.045, 0.038, 0.036), 0.0, 0.33)
BROW = make_mat("VigilBrow", (0.038, 0.032, 0.030), 0.0, 0.40)
EYE_WHITE = make_mat("VigilEyeWhite", (0.86, 0.85, 0.83), 0.0, 0.22)
IRIS = make_mat("VigilIris", (0.17, 0.33, 0.30), 0.0, 0.25)
PUPIL = make_mat("VigilPupil", (0.012, 0.012, 0.013), 0.0, 0.30)
CLOTH = make_mat("VigilCloth", (0.085, 0.095, 0.115), 0.05, 0.72)
CLOTH_DARK = make_mat("VigilClothDark", (0.045, 0.050, 0.062), 0.05, 0.66)
ACCENT = make_mat("VigilAccent", (0.10, 1.0, 0.42), 0.0, 0.30, (0.10, 1.0, 0.42), 3.2)

ROOT = bpy.data.objects.new("VigilHuman", None)
bpy.context.collection.objects.link(ROOT)


def uv_sphere(name, radius=1.0, segments=32, rings=20):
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


def parent(obj):
    obj.parent = ROOT
    return obj


def cap_mesh(obj, keep_z=0.0):
    """Keeps only the top or bottom cap of a sphere, for eyelids."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    for v in list(bm.verts):
        if (keep_z >= 0 and v.co.z < keep_z) or (keep_z < 0 and v.co.z > keep_z):
            bm.verts.remove(v)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bm.to_mesh(obj.data)
    bm.free()


HEAD_X = 0.615
HEAD_Y = 0.80
HEAD_Z = 0.93

head = uv_sphere("Head", 1.0, 56, 36)
for vert in head.data.vertices:
    x, y, z = vert.co
    x *= HEAD_X
    y *= HEAD_Y
    z *= HEAD_Z
    if z < -0.34:
        t = min(1.0, (-z - 0.34) / 0.58)
        x *= 1.0 - 0.12 * t
        y *= 1.0 - 0.09 * t
        y -= 0.026 * t
        if z < -0.66:
            x *= 0.97
    if z > 0.62:
        x *= 1.0 - 0.04 * min(1.0, (z - 0.62) / 0.40)
    if -0.58 < z < -0.16:
        x *= 1.0 + 0.05 * math.sin(math.pi * (z + 0.58) / 0.42)
    if y < 0.0:
        if 0.22 <= z <= 0.42 and abs(x) < 0.46:
            y += 0.020 * math.sin(math.pi * (z - 0.22) / 0.20)
        for sign in (-1, 1):
            d = math.hypot(x - sign * 0.25, z - 0.13)
            if d < 0.22 and y < -0.35:
                y += 0.030 * (1.0 - d / 0.22)
            d = math.hypot(x - sign * 0.38, z - 0.02)
            if d < 0.24 and y < -0.35:
                y -= 0.022 * (1.0 - d / 0.24)
        if -0.62 < z < -0.20:
            y -= 0.018 * math.sin(math.pi * (z + 0.62) / 0.42)
        if 0.02 < z < 0.36 and abs(x) < 0.17:
            ridge = 1.0 - abs(x) / 0.17
            y -= 0.055 * ridge * math.sin(math.pi * (z - 0.02) / 0.34)
    vert.co = (x, y, z)
smooth(head)
assign(head, SKIN)
parent(head)

head.shape_key_add(name="Basis")
jaw = head.shape_key_add(name="jawOpen")
for i, vert in enumerate(head.data.vertices):
    x, y, z = vert.co
    if z < 0.02 and y < -0.30:
        t = min(1.0, (-z + 0.05) / 0.90)
        weight = t * t
        jaw.data[i].co = (x * (1.0 - 0.05 * weight), y - 0.02 * weight, z - 0.20 * weight)
jaw.value = 0.0

mouth_inner = uv_sphere("Mouth", 1.0, 20, 14)
for vert in mouth_inner.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 0.17, y * 0.030, z * 0.055)
mouth_inner.location = (0.0, -0.702, -0.424)
smooth(mouth_inner)
assign(mouth_inner, SKIN_DARK)
parent(mouth_inner)

lips = uv_sphere("Lips", 1.0, 32, 20)
for vert in lips.data.vertices:
    x, y, z = vert.co
    taper = 1.0 - 0.18 * max(0.0, abs(z) / 0.05)
    vert.co = (x * 0.198, y * 0.032, z * 0.050 * taper)
lips.location = (0.0, -0.716, -0.428)
smooth(lips)
assign(lips, LIP)
parent(lips)

lips.shape_key_add(name="Basis")
viseme_specs = {
    "visA": (0.055, 0.010, 0.020),
    "visE": (0.070, 0.012, 0.026),
    "visI": (-0.035, 0.010, 0.014),
    "visO": (0.010, 0.022, 0.046),
    "visU": (-0.055, 0.026, 0.030),
    "visM": (0.030, 0.004, -0.030),
}
for name, (spread, push, drop) in viseme_specs.items():
    key = lips.shape_key_add(name=name)
    for i, vert in enumerate(lips.data.vertices):
        x, y, z = vert.co
        key.data[i].co = (
            x + x * spread * 2.4,
            y - push * 0.45,
            z + drop * (1.0 if z > 0 else 0.35),
        )
    key.value = 0.0

nose = uv_sphere("Nose", 1.0, 28, 18)
for vert in nose.data.vertices:
    x, y, z = vert.co
    t = (z + 1.0) * 0.5
    vert.co = (x * (0.044 + 0.020 * (1.0 - t)), y * (0.050 + 0.036 * (1.0 - t)), z * 0.108)
nose.location = (0.0, -0.802, 0.058)
smooth(nose)
assign(nose, SKIN)
parent(nose)

for sign in (-1, 1):
    ala = uv_sphere("Ala" + ("L" if sign < 0 else "R"), 1.0, 18, 12)
    for vert in ala.data.vertices:
        x, y, z = vert.co
        vert.co = (x * 0.042, y * 0.045, z * 0.032)
    ala.location = (sign * 0.052, -0.800, -0.046)
    smooth(ala)
    assign(ala, SKIN)
    parent(ala)

for sign in (-1, 1):
    nostril = uv_sphere("NostrilL" if sign < 0 else "NostrilR", 1.0, 14, 10)
    for vert in nostril.data.vertices:
        x, y, z = vert.co
        vert.co = (x * 0.017, y * 0.012, z * 0.011)
    nostril.location = (sign * 0.036, -0.826, -0.072)
    smooth(nostril)
    assign(nostril, SKIN_DARK)
    parent(nostril)

eyes = []
irises = []
pupils = []
eyelids = []
for sign in (-1, 1):
    label = "L" if sign < 0 else "R"
    eye = uv_sphere("Eye" + label, 0.089, 30, 22)
    for vert in eye.data.vertices:
        x, y, z = vert.co
        vert.co = (x, y * 0.55, z)
    eye.location = (sign * 0.218, -0.704, 0.106)
    smooth(eye)
    assign(eye, EYE_WHITE)
    parent(eye)
    eyes.append(eye)

    iris = uv_sphere("Iris" + label, 0.042, 24, 16)
    for vert in iris.data.vertices:
        x, y, z = vert.co
        vert.co = (x, y * 0.35, z)
    iris.location = (sign * 0.218, -0.748, 0.106)
    smooth(iris)
    assign(iris, IRIS)
    parent(iris)
    irises.append(iris)

    pupil = uv_sphere("Pupil" + label, 0.018, 18, 12)
    for vert in pupil.data.vertices:
        x, y, z = vert.co
        vert.co = (x, y * 0.30, z)
    pupil.location = (sign * 0.218, -0.755, 0.106)
    smooth(pupil)
    assign(pupil, PUPIL)
    parent(pupil)
    pupils.append(pupil)

    lid = uv_sphere("EyelidUpper" + label, 0.094, 24, 16)
    cap_mesh(lid, keep_z=0.062)
    lid.location = (sign * 0.218, -0.704, 0.106)
    lid.rotation_euler = (math.radians(-24), 0, 0)
    smooth(lid)
    assign(lid, SKIN)
    parent(lid)
    eyelids.append(lid)

    lower = uv_sphere("EyelidLower" + label, 0.092, 24, 16)
    cap_mesh(lower, keep_z=-0.070)
    lower.location = (sign * 0.218, -0.704, 0.106)
    lower.rotation_euler = (math.radians(18), 0, 0)
    smooth(lower)
    assign(lower, SKIN)
    parent(lower)
    eyelids.append(lower)

    brow = uv_sphere("Brow" + label, 1.0, 20, 12)
    for vert in brow.data.vertices:
        x, y, z = vert.co
        vert.co = (x * 0.128, y * 0.022, z * 0.015)
    brow.location = (sign * 0.214, -0.702, 0.232)
    brow.rotation_euler = (0.0, sign * math.radians(7), 0.0)
    smooth(brow)
    assign(brow, BROW)
    parent(brow)

    ear = uv_sphere("Ear" + label, 1.0, 18, 12)
    for vert in ear.data.vertices:
        x, y, z = vert.co
        vert.co = (x * 0.035, y * 0.115, z * 0.165)
    ear.location = (sign * 0.632, -0.044, 0.028)
    ear.rotation_euler = (0.0, sign * math.radians(-8), math.radians(6))
    smooth(ear)
    assign(ear, SKIN)
    parent(ear)

hair = uv_sphere("Hair", 1.0, 40, 26)
for vert in hair.data.vertices:
    x, y, z = vert.co
    x *= HEAD_X * 1.135
    y *= HEAD_Y * 1.105
    z *= HEAD_Z * 1.115
    if z < 0.62 and y < -0.38:
        z += 0.20 * (1.0 - min(1.0, abs(x) / 0.52))
        y -= 0.075 * (1.0 - min(1.0, abs(x) / 0.52))
    vert.co = (x, y, z)


def hairline(x, y, z):
    if y < -0.40:
        return 0.46 - 0.26 * min(1.0, abs(x) / 0.52)
    if abs(x) > 0.38:
        return -0.22
    return -0.52


bm = bmesh.new()
bm.from_mesh(hair.data)
for v in list(bm.verts):
    if v.co.z < hairline(v.co.x, v.co.y, v.co.z):
        bm.verts.remove(v)
bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
bm.to_mesh(hair.data)
bm.free()
smooth(hair)
assign(hair, HAIR)
solid = hair.modifiers.new("shell", "SOLIDIFY")
solid.thickness = 0.050
solid.offset = 1.0
parent(hair)

chin = uv_sphere("Chin", 1.0, 24, 16)
for vert in chin.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 0.098, y * 0.055, z * 0.070)
chin.location = (0.0, -0.556, -0.588)
smooth(chin)
assign(chin, SKIN)
parent(chin)

neck = uv_sphere("Neck", 1.0, 28, 20)
for vert in neck.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 0.285, y * 0.255, z * 0.52)
neck.location = (0.0, 0.010, -1.150)
smooth(neck)
assign(neck, SKIN)
parent(neck)

torso = uv_sphere("Torso", 1.0, 36, 24)
for vert in torso.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 1.52, y * 0.60, z * 0.86)
torso.location = (0.0, 0.060, -2.050)
smooth(torso)
assign(torso, CLOTH)
parent(torso)

shoulders = uv_sphere("Shoulders", 1.0, 32, 20)
for vert in shoulders.data.vertices:
    x, y, z = vert.co
    vert.co = (x * 1.66, y * 0.52, z * 0.46)
shoulders.location = (0.0, 0.030, -1.680)
smooth(shoulders)
assign(shoulders, CLOTH_DARK)
parent(shoulders)

bpy.ops.mesh.primitive_torus_add(major_radius=0.40, minor_radius=0.075, major_segments=40, minor_segments=10, location=(0.0, -0.10, -1.520))
collar = bpy.context.object
collar.name = "Collar"
collar.scale = (1.25, 1.0, 0.55)
assign(collar, CLOTH_DARK)
parent(collar)

bpy.ops.mesh.primitive_cylinder_add(vertices=32, radius=0.095, depth=0.05, location=(0.0, -0.470, -1.900))
core = bpy.context.object
core.name = "ChestCore"
core.rotation_euler = (math.radians(90), 0, 0)
assign(core, ACCENT)
parent(core)

bpy.ops.mesh.primitive_torus_add(major_radius=0.125, minor_radius=0.018, major_segments=32, minor_segments=8, location=(0.0, -0.450, -1.900))
core_ring = bpy.context.object
core_ring.name = "CoreRing"
core_ring.rotation_euler = (math.radians(90), 0, 0)
assign(core_ring, CLOTH_DARK)
parent(core_ring)

for obj in list(ROOT.children):
    obj.select_set(False)
bpy.context.view_layer.update()

BODY_ONLY = os.environ.get("BODY_ONLY") == "1"
if BODY_ONLY:
    keep = {"VigilHuman", "Torso", "Shoulders", "Collar", "ChestCore", "CoreRing", "Neck"}
    for obj in list(bpy.data.objects):
        if obj.name not in keep:
            bpy.data.objects.remove(obj, do_unlink=True)
    GLB_PATH = os.path.join(OUT_DIR, "vigil-body.glb")

os.makedirs(OUT_DIR, exist_ok=True)
bpy.ops.export_scene.gltf(filepath=GLB_PATH, export_format="GLB", export_morph=True, export_apply=False, export_yup=True)

print("GLB_WRITTEN", GLB_PATH, os.path.getsize(GLB_PATH))
