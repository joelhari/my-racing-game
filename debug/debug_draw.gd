extends Node

@onready var draw_debug: MeshInstance3D = $MeshInstance3D

const DRAW_DEBUG: bool = true


func _physics_process(_delta: float) -> void:
    if draw_debug.mesh is not ImmediateMesh:
        return
    var mesh: ImmediateMesh = draw_debug.mesh
    mesh.clear_surfaces()


func draw_line(start: Vector3, end: Vector3, color: Color = Color.RED) -> void:
    if not DRAW_DEBUG:
        return
    
    if start.is_equal_approx(end):
        return

    if draw_debug.mesh is not ImmediateMesh:
        return
    
    var mesh: ImmediateMesh = draw_debug.mesh
    mesh.surface_begin(Mesh.PRIMITIVE_LINES)
    mesh.surface_set_color(color)
    mesh.surface_add_vertex(start)
    mesh.surface_add_vertex(end)
    mesh.surface_end()


func draw_vector(vector: Vector3, position: Vector3, color: Color = Color.RED) -> void:
    if not DRAW_DEBUG:
        return

    if position.is_zero_approx():
        return

    if draw_debug.mesh is not ImmediateMesh:
        return
    
    var mesh: ImmediateMesh = draw_debug.mesh
    mesh.surface_begin(Mesh.PRIMITIVE_LINES)
    mesh.surface_set_color(color)
    mesh.surface_add_vertex(position)
    mesh.surface_add_vertex(position + vector)
    mesh.surface_end()
