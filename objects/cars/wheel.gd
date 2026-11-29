class_name Wheel
extends RayCast3D


@export var wheel_radius: float = 0.275
@export var is_steering: bool = false
@export var is_accelerating: bool = false
@export var is_breaking: bool = true

@export_group("Suspension")
@export var spring_strength: float = 150000.0
@export var spring_damping: float = 4000.0
@export var rest_dist: float = 0.42
@export var over_extend: float = 0.2

@export_group("Tire")
@export var slip_factor: float = 0.3

@onready var mesh: Node3D = get_child(0)

var rpm: float = 0.0
var wheel_lateral: float = 0.0
var wheel_lateral_over: bool = false
var suspension_force: float = 0.0

const GRAVITY: float = 9.8


func _ready() -> void:
    target_position.y = -(rest_dist + wheel_radius + over_extend)


func apply_wheel_physics_to_car(
    car: Car,
    accelerate_strength: float,
    break_strength: float,
    delta: float
) -> void:
    if not is_colliding():
        return

    # update the raycast target position
    target_position.y = -(rest_dist + wheel_radius + over_extend)

    # TODO: Instead of collision point, could use wheel.mesh.global_position
    # TODO: Decide wheater to apply the acceleration force at the center of
    #       the wheel or on the road contact point.
    #var contact: Vector3 = mesh.global_position
    var contact: Vector3 = get_collision_point()
    var contact_normal: Vector3 = get_collision_normal()
    
    #var contact_up: Vector3 = contact_normal
    var contact_forward: Vector3 = (-global_basis.z).slide(contact_normal)
    var contact_lateral: Vector3 = global_basis.x.slide(contact_normal)
    
    var wheel_velocity: Vector3 = car.get_point_velocity(contact)
    var wheel_forward_velocity: float = contact_forward.dot(wheel_velocity)
    var wheel_lateral_velocity: float = contact_lateral.dot(wheel_velocity)
    
    var force_vector: Vector3 = Vector3.ZERO
    var force_position: Vector3 = contact - car.global_position
    var force_global_position: Vector3 = car.global_position + force_position
    
    # --------- Suspension --------------------------------------------------- #
    var spring_up_direction: Vector3 = global_basis.y
    var spring_length: float = global_position.distance_to(contact) - wheel_radius
    var offset: float = rest_dist - spring_length

    # update mesh position
    mesh.position.y = -spring_length

    var spring_force: float = spring_strength * offset

    var relative_velocity: float = spring_up_direction.dot(wheel_velocity)
    var spring_damping_force: float = spring_damping * relative_velocity

    # TODO: When back wheels are larger, e.g. the car is slightly tilted,
    #       applying the force in the spring up direction causes the car to move.
    suspension_force = (spring_force - spring_damping_force)
    var wheel_load: float = (max(suspension_force, 0.0) / GRAVITY)
    var normal_force: Vector3 = suspension_force * spring_up_direction
    force_vector += normal_force
    DebugDraw.draw_vector(0.001 * normal_force, force_global_position)
    #force_vector += (spring_force - spring_damping_force) * contact_normal
    # ------------------------------------------------------------------------ #
    
    var rel_wheel_load: float = (wheel_load / (car.mass/4.0))
    
    # --------- Acceleration ------------------------------------------------- #
    # TODO: With -wheel.global_basis.z, if the car is tilted upwards, the
    #       acceleratio force is tilted upwards too. Probably should go
    #       along the road surface?
    # TODO: improve wheels rotation (e.g., rotation when in the air)
    rpm = 60.0 * wheel_forward_velocity / (2.0 * wheel_radius * PI)
    mesh.rotate_x(-wheel_forward_velocity * delta / wheel_radius)

    if is_accelerating and not is_zero_approx(accelerate_strength):
        var forward_force: Vector3 = contact_forward * accelerate_strength * rel_wheel_load
        force_vector += forward_force
        DebugDraw.draw_vector(0.001 * forward_force, force_global_position)
    # ------------------------------------------------------------------------ #
    
    # --------- Breaking ----------------------------------------------------- #
    if is_breaking and not is_zero_approx(break_strength):
        var forward_force: Vector3 = -contact_forward * break_strength * rel_wheel_load
        force_vector += forward_force
        DebugDraw.draw_vector(0.001 * forward_force, force_global_position)
    # ------------------------------------------------------------------------ #
    
    # --------- Lateral forces ----------------------------------------------- #
    var desired_velocity_change = -wheel_lateral_velocity * slip_factor
    var desired_acceleration = desired_velocity_change / delta
    
    #wheel_lateral = desired_acceleration * ((car.mass)/4.0)
    #var required_lateral_force = contact_lateral * desired_acceleration * ((car.mass)/4.0)
    wheel_lateral = desired_acceleration * wheel_load
    wheel_lateral_over = false
    if abs(wheel_lateral) >= 5_000.0 * rel_wheel_load:
        wheel_lateral = sign(wheel_lateral) * 5_000.0 * rel_wheel_load
        wheel_lateral_over = true
    var required_lateral_force = contact_lateral * wheel_lateral
    var lateral_force = required_lateral_force
    
    force_vector += lateral_force
    DebugDraw.draw_vector(0.001 * lateral_force, force_global_position)
    # ------------------------------------------------------------------------ #

    # TODO: Decide wheater to apply the suspension force at the center of
    #       the wheel or on the road contact point.
    #contact = mesh.global_position
    #var force_position: Vector3 = contact - car.global_position
    car.apply_force(force_vector, force_position)
