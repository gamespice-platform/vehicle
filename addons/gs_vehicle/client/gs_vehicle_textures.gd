extends RefCounted

## A vehicle's textures by quality setting. The definition's [code]meta.textures[/code] maps a
## tier ([constant TIERS]) to a folder; a material texture whose file name is in that folder is
## swapped for it, on a copy of the material. No `class_name`: preload this by path.

const TIERS: Array[String] = ["low", "medium", "high", "very_high", "ultra"]
const SLOTS: Array[StringName] = [
	&"albedo_texture", &"normal_texture", &"roughness_texture",
	&"metallic_texture", &"ao_texture", &"emission_texture",
]

## Source material id + tier -> the copy, so a fleet of one vehicle shares it.
static var _copies: Dictionary = {}


## The tier for a quality setting: its name, or 0 (low) to 4 (ultra).
static func tier(quality: Variant) -> String:
	if quality is int or quality is float:
		return TIERS[clampi(int(quality), 0, TIERS.size() - 1)]
	var name := str(quality).to_lower().replace(" ", "_").replace("-", "_")
	return name if TIERS.has(name) else "high"


## The folder of [param wanted], or of the nearest tier the definition has; "" without any.
static func folder(def: Object, wanted: String) -> String:
	var folders: Variant = def.meta.get("textures") if def != null else null
	if not folders is Dictionary:
		return ""
	var at := TIERS.find(tier(wanted))
	for step in TIERS.size():
		for index: int in [at - step, at + step]:
			if index >= 0 and index < TIERS.size() and (folders as Dictionary).has(TIERS[index]):
				return str(folders[TIERS[index]])
	return ""


## Swaps [param root]'s textures for [param wanted]'s; how many surfaces changed.
static func apply(root: Node, def: Object, wanted: Variant) -> int:
	var dir := folder(def, tier(wanted))
	if dir.is_empty() or root == null:
		return 0
	var changed := 0
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh_node := node as MeshInstance3D
		if mesh_node.mesh == null:
			continue
		for surface in mesh_node.mesh.get_surface_count():
			var material := mesh_node.mesh.surface_get_material(surface) as BaseMaterial3D
			if material == null:
				continue
			var copy := _tiered(material, dir)
			if copy != null:
				mesh_node.set_surface_override_material(surface, copy)
				changed += 1
	return changed


static func _tiered(material: BaseMaterial3D, dir: String) -> BaseMaterial3D:
	var key := "%d:%s" % [material.get_instance_id(), dir]
	if _copies.has(key):
		return _copies[key]
	var copy: BaseMaterial3D = null
	for slot in SLOTS:
		var texture := material.get(slot) as Texture2D
		if texture == null:
			continue
		var path := dir.path_join(texture.resource_path.get_file())
		if path == texture.resource_path or not ResourceLoader.exists(path):
			continue
		if copy == null:
			copy = material.duplicate() as BaseMaterial3D
		copy.set(slot, load(path))
	_copies[key] = copy
	return copy
