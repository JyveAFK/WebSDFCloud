class_name WebSight
extends RefCounted
## Line of sight through clouds, dust and gas together.
##
## Asks every node in the group "web_sight" for its get_visibility(from, to):
## WebCloudRenderer and WebGasField join it by themselves.

const strGroup := "web_sight"


## How much can be seen between two scene positions: 1 = clear air, 0 = nothing.
## Walls are not counted; see can_see().
static func get_visibility(nodAny: Node, vc3From: Vector3, vc3To: Vector3) -> float:
	var fltVisible := 1.0
	for nodEach in nodAny.get_tree().get_nodes_in_group(strGroup):
		fltVisible *= nodEach.call("get_visibility", vc3From, vc3To)
		if fltVisible < 0.005:
			return 0.0
	return fltVisible


## Can something at vc3From see something at vc3To? fltNeeded is the visibility
## it takes (sharp-eyed: 0.05, half asleep: 0.4). Give intWallMask (physics
## layers) to let walls block sight too; intWallMask works only while physics
## may be asked, so call it from _physics_process(). ridIgnoreArray: bodies to skip.
static func can_see(nodAny: Node3D, vc3From: Vector3, vc3To: Vector3, fltNeeded: float = 0.15, intWallMask: int = 0, ridIgnoreArray: Array[RID] = []) -> bool:
	if intWallMask != 0:
		var objQuery := PhysicsRayQueryParameters3D.create(vc3From, vc3To, intWallMask, ridIgnoreArray)
		if not nodAny.get_world_3d().direct_space_state.intersect_ray(objQuery).is_empty():
			return false
	return get_visibility(nodAny, vc3From, vc3To) >= fltNeeded
