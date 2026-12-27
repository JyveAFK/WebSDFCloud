class_name WebGasCanister
extends RigidBody3D
## A thrown or launched gas canister. It leaves a puffy trail in the air, and
## releases gas into the WebGasField around it once it has come down.
##
## Add one, set its position and call launch(), or use launch_at() to lob it onto
## a target. Give it your own mesh and collision shape as children if you like;
## without them it makes a small cylinder.

signal gas_started(intRelease: int)

const intTrailPuffs := 72

## Gas released, in cubic metres.
@export var fltVolume: float = 1200.0
## Seconds the gas stays before clearing.
@export var fltHoldSeconds: float = 20.0
## Seconds after first touching something until the gas starts.
@export var fltFuseSeconds: float = 0.25
## Metres between trail puffs, and the size they grow to.
@export var fltTrailSpacing: float = 0.38
@export var fltTrailSize: float = 0.62
## Seconds a trail puff lasts.
@export var fltTrailSeconds: float = 2.6
## Remove the canister this long after its gas started (0 = keep it).
@export var fltRemoveSeconds: float = 40.0

var bolReleased: bool = false
var _bolTouched: bool = false
var _fltSinceTouch: float = 0.0
var _fltSinceRelease: float = 0.0
var _nodTrail: MultiMeshInstance3D
var _resTrailMaterial: ShaderMaterial
var _resLineMaterial: ShaderMaterial
## Trail puffs: position and age, oldest first.
var _vc3PuffArray := PackedVector3Array()
var _fltAgeArray := PackedFloat32Array()
var _vc3LastPuff: Vector3
var _nodField: WebGasField


func _ready() -> void:
	contact_monitor = true
	max_contacts_reported = 1
	continuous_cd = true
	body_entered.connect(func(_nodBody: Node) -> void: _bolTouched = true)
	if find_children("*", "CollisionShape3D", false, false).is_empty():
		_build_body()
	_build_trail()
	_vc3LastPuff = global_position


func _build_body() -> void:
	mass = 0.5
	angular_damp = 1.5
	var resMaterial := PhysicsMaterial.new()
	resMaterial.bounce = 0.25
	resMaterial.friction = 0.9
	physics_material_override = resMaterial
	var resShape := CylinderShape3D.new()
	resShape.radius = 0.09
	resShape.height = 0.32
	var nodShape := CollisionShape3D.new()
	nodShape.shape = resShape
	add_child(nodShape)
	var resMesh := CylinderMesh.new()
	resMesh.top_radius = 0.09
	resMesh.bottom_radius = 0.09
	resMesh.height = 0.32
	resMesh.radial_segments = 12
	var resLook := StandardMaterial3D.new()
	resLook.albedo_color = Color(0.85, 0.6, 0.12)
	var nodMesh := MeshInstance3D.new()
	nodMesh.mesh = resMesh
	nodMesh.material_override = resLook
	add_child(nodMesh)


func _build_trail() -> void:
	_resTrailMaterial = ShaderMaterial.new()
	_resTrailMaterial.shader = preload("res://web_gas/shaders/web_gas_trail.gdshader")
	_resLineMaterial = ShaderMaterial.new()
	_resLineMaterial.shader = preload("res://web_gas/shaders/web_gas_trail_line.gdshader")
	_resTrailMaterial.next_pass = _resLineMaterial
	var resSphere := SphereMesh.new()
	resSphere.radius = 1.0
	resSphere.height = 2.0
	resSphere.radial_segments = 20
	resSphere.rings = 10
	var resMultiMesh := MultiMesh.new()
	resMultiMesh.transform_format = MultiMesh.TRANSFORM_3D
	resMultiMesh.mesh = resSphere
	resMultiMesh.instance_count = intTrailPuffs
	resMultiMesh.visible_instance_count = 0
	_nodTrail = MultiMeshInstance3D.new()
	_nodTrail.multimesh = resMultiMesh
	_nodTrail.material_override = _resTrailMaterial
	_nodTrail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nodTrail.top_level = true
	_nodTrail.extra_cull_margin = 200.0
	add_child(_nodTrail)
	_nodTrail.global_transform = Transform3D.IDENTITY


## A canister and trail too small to see, for WebGasField to draw once so their
## shaders are compiled before the first throw. The caller frees it.
static func make_speck(nodParent: Node, vc3ScenePos: Vector3) -> WebGasCanister:
	var nodSpeck := WebGasCanister.new()
	nodSpeck.name = "WarmUp"
	nodSpeck.freeze = true
	nodSpeck.collision_layer = 0
	nodSpeck.collision_mask = 0
	nodSpeck.process_mode = Node.PROCESS_MODE_DISABLED
	nodParent.add_child(nodSpeck)
	nodSpeck.global_position = vc3ScenePos
	for nodChild in nodSpeck.find_children("*", "MeshInstance3D", false, false):
		(nodChild as MeshInstance3D).scale = Vector3.ONE * 0.002
	nodSpeck._nodTrail.multimesh.set_instance_transform(0, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), vc3ScenePos))
	nodSpeck._nodTrail.multimesh.visible_instance_count = 1
	return nodSpeck


## Send it off with a velocity (metres per second).
func launch(vc3Velocity: Vector3) -> void:
	linear_velocity = vc3Velocity
	angular_velocity = Vector3(randf_range(-9.0, 9.0), randf_range(-4.0, 4.0), randf_range(-9.0, 9.0))


## Lob it so it comes down on vc3Target after fltSeconds in the air.
func launch_at(vc3Target: Vector3, fltSeconds: float = 1.2) -> void:
	var fltGravity: float = ProjectSettings.get_setting("physics/3d/default_gravity") * gravity_scale
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	launch((vc3Target - global_position) / fltSeconds + Vector3.UP * fltGravity * fltSeconds * 0.5)


func _physics_process(fltDelta: float) -> void:
	if not _bolTouched or bolReleased:
		return
	# It has landed: stop it rolling away for ever.
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 1.5
	_fltSinceTouch += fltDelta
	if _fltSinceTouch < fltFuseSeconds:
		return
	var nodField := WebGasField.find_field(self, global_position)
	if nodField == null or not nodField.bolReady:
		return
	bolReleased = true
	var intRelease := nodField.release(global_position, fltVolume, fltHoldSeconds)
	if intRelease > 0:
		gas_started.emit(intRelease)


func _process(fltDelta: float) -> void:
	if bolReleased:
		_fltSinceRelease += fltDelta
		if fltRemoveSeconds > 0.0 and _fltSinceRelease > fltRemoveSeconds:
			queue_free()
			return
	_update_trail(fltDelta)


func _update_trail(fltDelta: float) -> void:
	for intPuff in _fltAgeArray.size():
		_fltAgeArray[intPuff] += fltDelta
	while not _fltAgeArray.is_empty() and _fltAgeArray[0] > fltTrailSeconds:
		_fltAgeArray.remove_at(0)
		_vc3PuffArray.remove_at(0)
	if not bolReleased:
		# Several puffs in one frame when it is fast.
		var fltGap := global_position.distance_to(_vc3LastPuff)
		while fltGap > fltTrailSpacing:
			_vc3LastPuff = _vc3LastPuff.move_toward(global_position, fltTrailSpacing)
			fltGap -= fltTrailSpacing
			if _fltAgeArray.size() >= intTrailPuffs:
				_fltAgeArray.remove_at(0)
				_vc3PuffArray.remove_at(0)
			_vc3PuffArray.append(_vc3LastPuff + Vector3(randf_range(-0.1, 0.1), randf_range(-0.1, 0.1), randf_range(-0.1, 0.1)))
			_fltAgeArray.append(0.0)
	var resMultiMesh := _nodTrail.multimesh
	if _fltAgeArray.is_empty():
		resMultiMesh.visible_instance_count = 0
		return
	var intShown: int = 0
	for intPuff in _fltAgeArray.size():
		var fltAge := _fltAgeArray[intPuff] / fltTrailSeconds
		# Thin behind the canister, swelling, then shrinking away.
		var fltWobble := 0.8 + 0.4 * fposmod(_vc3PuffArray[intPuff].dot(Vector3(3.1, 5.7, 4.3)), 1.0)
		var fltSize := fltTrailSize * fltWobble * lerpf(0.35, 1.0, smoothstep(0.0, 0.35, fltAge)) * (1.0 - smoothstep(0.6, 1.0, fltAge))
		if fltSize < 0.1:
			continue  # the outline would show as a dot
		var vc3Spot := _vc3PuffArray[intPuff] + Vector3.UP * fltAge * 0.35
		resMultiMesh.set_instance_transform(intShown, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * fltSize), vc3Spot))
		intShown += 1
	resMultiMesh.visible_instance_count = intShown
	if _nodField == null or not is_instance_valid(_nodField):
		_nodField = get_tree().get_first_node_in_group(WebGasField.strGroup) as WebGasField
	if _nodField != null:
		for resMaterial: ShaderMaterial in [_resTrailMaterial, _resLineMaterial]:
			_nodField.apply_look(resMaterial)
		_resLineMaterial.set_shader_parameter("fltLineWidth", _nodField.fltLineWidth if _nodField.intStyle == WebGasField.GasStyle.ANIME else 0.0)
