extends RefCounted

## A vehicle's textures by quality setting. The definition's [code]meta.textures[/code] maps a
## tier ([constant TIERS]) to a folder; a material texture whose file name is in that folder is
## swapped for it, on a copy of the material. No `class_name`: preload this by path.

const TIERS: Array[String] = ["low", "medium", "high", "very_high", "ultra"]
## The tier for each step of the stock `texture_quality` setting. 3 was "ultra" before
## "very_high" had a value, and saved settings hold it, so "very_high" is 4.
const SETTING_TIERS: Array[String] = ["low", "medium", "high", "ultra", "very_high"]
const COPY_META := &"gs_vehicle_tier"
const FOLLOWER := "TextureFollower"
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


## The tier for a `texture_quality` value: a number is a step of the setting, a string a tier name.
static func for_setting(value: Variant) -> String:
	if value is int or value is float:
		return SETTING_TIERS[clampi(int(value), 0, SETTING_TIERS.size() - 1)]
	return tier(value)


## Dresses [param root] by [param store]'s `texture_quality` (duck-typed `get_value` and
## `changed`, as gs-settings) now and each time it changes, until the vehicle is freed.
static func follow(root: Node, def: Object, store: Object) -> void:
	var value: Variant = store.call(&"get_value", &"texture_quality") if store != null else null
	apply(root, def, for_setting(value))
	if root == null or store == null or not store.has_signal(&"changed") or root.has_node(FOLLOWER):
		return
	var follower := Follower.new()
	follower.name = FOLLOWER
	follower.retier = func(next: Variant) -> void: apply(root, def, next)
	follower.to_tier = for_setting
	root.add_child(follower)
	store.connect(&"changed", follower.on_changed)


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
			var worn := mesh_node.get_surface_override_material(surface)
			if copy != null:
				mesh_node.set_surface_override_material(surface, copy)
				changed += 1
			elif worn != null and worn.has_meta(COPY_META):
				# Back to the tier the model itself references.
				mesh_node.set_surface_override_material(surface, null)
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
			copy.set_meta(COPY_META, true)
		copy.set(slot, load(path))
	_copies[key] = copy
	return copy


## A child of a dressed vehicle: the settings connection goes when the vehicle does.
class Follower:
	extends Node

	var retier: Callable
	var to_tier: Callable

	func on_changed(key: StringName, value: Variant, _why: Variant = null) -> void:
		if key == &"texture_quality":
			retier.call(to_tier.call(value))
