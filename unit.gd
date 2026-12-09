extends Node3D
class_name SFUnit

var unit_id := -1
var owner_peer := 1
var owner_name := "Commander"
var team_color := Color(0.2, 0.55, 0.95)
var kind := "tank"
var hp := 100.0
var destination := Vector3.ZERO
var move_speed := 5.0
var cooldown := 0.0
var selected := false
var body_mat: StandardMaterial3D

func _ready() -> void:
    destination = position
    _build_model()

func _mat(c: Color, metal := 0.18) -> StandardMaterial3D:
    var m := StandardMaterial3D.new()
    m.albedo_color = c
    m.metallic = metal
    m.roughness = 0.7
    return m

func _add_mesh(mesh: Mesh, at: Vector3, mat: Material) -> void:
    var n := MeshInstance3D.new()
    n.mesh = mesh
    n.position = at
    n.material_override = mat
    add_child(n)

func _box(size: Vector3, at: Vector3, mat: Material) -> void:
    var m := BoxMesh.new()
    m.size = size
    _add_mesh(m, at, mat)

func _build_model() -> void:
    body_mat = _mat(team_color)
    var dark := _mat(Color(0.08,0.09,0.08))
    match kind:
        "tank":
            _box(Vector3(2.8,0.8,4.0), Vector3(0,0.8,0), body_mat)
            var turret := CylinderMesh.new()
            turret.top_radius = 0.7
            turret.bottom_radius = 0.85
            turret.height = 0.5
            _add_mesh(turret, Vector3(0,1.4,0), body_mat)
            _box(Vector3(0.17,0.17,2.4), Vector3(0,1.45,-1.5), dark)
            _box(Vector3(0.45,0.55,4.0), Vector3(-1.5,0.5,0), dark)
            _box(Vector3(0.45,0.55,4.0), Vector3(1.5,0.5,0), dark)
        "fighter":
            _box(Vector3(0.8,0.5,5.0), Vector3(0,4.2,0), body_mat)
            _box(Vector3(7.0,0.16,1.4), Vector3(0,4.0,0), body_mat)
            _box(Vector3(2.0,0.12,0.8), Vector3(0,4.25,1.8), body_mat)
        "helicopter":
            var cabin := SphereMesh.new()
            cabin.radius = 0.9
            cabin.height = 1.5
            _add_mesh(cabin, Vector3(0,3.0,0), body_mat)
            _box(Vector3(0.22,0.22,3.0), Vector3(0,3.1,2.0), body_mat)
            _box(Vector3(7.0,0.08,0.2), Vector3(0,4.0,0), dark)
            _box(Vector3(0.15,0.08,1.5), Vector3(0,4.0,0), dark)
        "infantry":
            var torso := CapsuleMesh.new()
            torso.radius = 0.3
            torso.height = 1.1
            _add_mesh(torso, Vector3(0,1.0,0), body_mat)
            var head := SphereMesh.new()
            head.radius = 0.22
            head.height = 0.44
            _add_mesh(head, Vector3(0,1.7,0), _mat(Color(0.72,0.58,0.43)))
            _box(Vector3(0.12,0.12,1.0), Vector3(0.25,1.1,-0.35), dark)
    _update_selection_ring()

func _update_selection_ring() -> void:
    var ring := MeshInstance3D.new()
    var torus := TorusMesh.new()
    torus.inner_radius = 1.7 if kind == "tank" else 1.1
    torus.outer_radius = torus.inner_radius + 0.08
    ring.mesh = torus
    ring.position.y = 0.12
    var rm := _mat(Color(1.0,0.85,0.15) if selected else Color(team_color.r,team_color.g,team_color.b,0.0), 0)
    rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    ring.material_override = rm
    add_child(ring)

func set_selected(value: bool) -> void:
    selected = value
    for child in get_children():
        if child is MeshInstance3D and child.mesh is TorusMesh:
            child.queue_free()
    _update_selection_ring()

func set_destination(p: Vector3) -> void:
    destination = Vector3(p.x, position.y, p.z)

func server_tick(delta: float) -> void:
    cooldown = maxf(0.0, cooldown - delta)
    var target := Vector3(destination.x, position.y, destination.z)
    if position.distance_to(target) > 0.2:
        var old := position
        position = position.move_toward(target, move_speed * delta)
        var dir := position - old
        if dir.length() > 0.01:
            rotation.y = atan2(-dir.x, -dir.z)

func state_dict() -> Dictionary:
    return {"id":unit_id,"owner":owner_peer,"name":owner_name,"color":team_color.to_html(),
        "kind":kind,"x":position.x,"y":position.y,"z":position.z,
        "dx":destination.x,"dz":destination.z,"hp":hp}
