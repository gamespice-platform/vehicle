extends RefCounted

## The animator's two space queries. It has no entry point of its own: only the
## animator's physics tick calls it.


## Metres from [param origin] to what is under it.
static func height(body: Node3D, ray: PhysicsRayQueryParameters3D, origin: Vector3) -> float:
	ray.from = origin
	ray.to = origin + Vector3.DOWN * 200.0
	var hit := body.get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty():
		return 200.0
	var point: Vector3 = hit["position"]
	return origin.y - point.y


## A wheel's rise above (or droop below) its rest [param hub].
static func rise(body: Node3D, ray: PhysicsRayQueryParameters3D, hub: Vector3, up: Vector3, radius: float, travel: float) -> float:
	ray.from = hub + up * travel
	ray.to = hub - up * (radius + travel)
	var space := body.get_world_3d().direct_space_state
	var hit := space.intersect_ray(ray)
	if hit.is_empty():
		return -travel
	var point: Vector3 = hit["position"]
	return clampf((point - hub).dot(up) + radius, -travel, travel)
