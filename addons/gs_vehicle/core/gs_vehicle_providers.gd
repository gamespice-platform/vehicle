extends RefCounted

## Vehicles that arrive with another addon: every [code]res://addons/<name>/vehicle_provider.gd[/code]
## names its catalogue and its credits, and they are merged here.
##
## [codeblock]
## static func catalogue_path() -> String   # a GSVehicleCatalogue json
## static func credits() -> Array
## [/codeblock]
##
## [b]Found by looking, never by name[/b], so a build without the addon has no vehicles and no
## error, and a provider in a mounted pack is found like a linked one. No `class_name`: preload
## or load this by path.

const Catalogue := preload("gs_vehicle_catalogue.gd")

const ROOT := "res://addons"
const FILE := "vehicle_provider.gd"


## Every provider under [param root], in name order: [{name, script, catalogue_path, credits}].
# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
static func providers(root: String = ROOT) -> Array[Dictionary]:
	var out: Array[Dictionary] = []

	# Asked first: listing a folder that is not there is an engine error.
	if not DirAccess.dir_exists_absolute(root):
		return out

	var names := DirAccess.get_directories_at(root)
	names.sort()

	for name in names:
		var path := "%s/%s/%s" % [root, name, FILE]

		# ResourceLoader, because an exported build lists the compiled script, not the .gd.
		if not ResourceLoader.exists(path):
			continue

		var script := load(path) as GDScript

		if script == null or not _has(script, "catalogue_path"):
			GSLog.warn("vehicle", "a vehicle provider has no catalogue_path()", {"path": path})
			continue

		var credits: Variant = script.call("credits") if _has(script, "credits") else []
		out.append({
			"name": name,
			"script": path,
			"catalogue_path": str(script.call("catalogue_path")),
			"credits": credits if credits is Array else [],
		})

	return out


## Every provider's vehicles in one catalogue; empty when there is none. An id two providers
## use stays with the first by name.
# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
static func catalogue(root: String = ROOT) -> Catalogue:
	var out := Catalogue.new()

	for provider in providers(root):
		merge(out, read(str(provider["catalogue_path"])))

	return out


## Adds [param from]'s vehicles that [param into] does not have yet; the ids added.
# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
static func merge(into: Catalogue, from: Catalogue) -> PackedStringArray:
	var added := PackedStringArray()

	if from == null:
		return added

	for def in from.vehicles:
		if into.has(def.id):
			GSLog.warn("vehicle", "two vehicle providers use one id", {"id": String(def.id)})
		else:
			var done := into.add(def)
			if done.ok:
				added.append(String(def.id))
			else:
				GSLog.warn("vehicle", "a provider's vehicle is not valid", {"id": String(def.id), "why": str(done.error)})

	return added


## The catalogue json at [param path], or null.
# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
static func read(path: String) -> Catalogue:
	if not FileAccess.file_exists(path):
		GSLog.warn("vehicle", "a vehicle catalogue is not there", {"path": path})
		return null

	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))

	if not data is Dictionary:
		GSLog.warn("vehicle", "a vehicle catalogue is not json", {"path": path})
		return null

	return Catalogue.from_dictionary(data)


# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
static func credits(root: String = ROOT) -> Array:
	var out: Array = []

	for provider in providers(root):
		out.append_array(provider["credits"])

	return out


# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
static func _has(script: GDScript, method: String) -> bool:
	return script.get_script_method_list().any(func(m: Dictionary) -> bool: return m["name"] == method)
