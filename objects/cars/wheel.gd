class_name Wheel
extends RayCast3D


@export var wheel_radius: float = 0.275
@export var is_steering: bool = false
@export var is_accelerating: bool = false
@export var is_braking: bool = true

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

var previous_spring_length: float = 0.0
var was_grounded: bool = false

# TODO: use acctual gravity instead of a constant value
const GRAVITY: float = 9.8


func _ready() -> void:
    target_position.y = -(rest_dist + wheel_radius + over_extend)


func apply_wheel_physics_to_car(
    car: Car,
    accelerate_strength: float,
    brake_strength: float,
    delta: float
) -> void:
    if not is_colliding():
        was_grounded = false
        return

    # update the raycast target position
    target_position.y = -(rest_dist + wheel_radius + over_extend)

    # TODO: Instead of collision point, could use wheel.mesh.global_position
    # TODO: Decide wheater to apply the acceleration force at the center of
    #       the wheel or on the road contact point.
    #var contact: Vector3 = mesh.global_position
    var contact: Vector3 = get_collision_point()
    var contact_normal: Vector3 = get_collision_normal()
    assert(contact_normal.is_normalized())
    
    #var contact_up: Vector3 = contact_normal
    var contact_forward: Vector3 = (
        (-global_basis.z).slide(contact_normal).normalized())
    var contact_lateral: Vector3 = (
        contact_forward.cross(contact_normal).normalized())
    # NOTE: Using the following calculations to get the contact_lateral vector
    #       can result in the contact_forward and contact_lateral vectors to not
    #       be perpendicular to each other.
    #var contact_lateral: Vector3 = (
    #    global_basis.x.slide(contact_normal).normalized())
    
    # WARNING: wheel_velocity is the wheels velocity in world space. If the car
    #          was on a moving platform, the velocity relative to the collision
    #          object would need to be calculated here. 
    var wheel_velocity: Vector3 = car.get_point_velocity(contact)
    var wheel_forward_velocity: float = wheel_velocity.dot(contact_forward)
    var wheel_lateral_velocity: float = wheel_velocity.dot(contact_lateral)
    
    var force_vector: Vector3 = Vector3.ZERO
    var force_position: Vector3 = contact - car.global_position
    var force_global_position: Vector3 = car.global_position + force_position
    
    # --------- Suspension --------------------------------------------------- #
    var spring_up_direction: Vector3 = global_basis.y
    assert(spring_up_direction.is_normalized())
    
    # NOTE: Calculating ray distance using the dot product (skalares Produkt) is
    #       more efficient than using the `distance_to` method, since the
    #       `distance_to` method includes calculating a square root.
    #       However, the dot product only works if `spring_up_direction` is
    #       normalized and parallel to `(global_position - contact)`.
    #var ray_distance: float = global_position.distance_to(contact)
    var ray_distance: float = (global_position - contact).dot(spring_up_direction)
    var spring_length: float = ray_distance - wheel_radius
    
    # TODO: limit spring length
    #var spring_length = clampf(
    #    ray_distance - wheel_radius,
    #    wheel_radius, 
    #    suspension_rest_length - suspension_travel
    #    )
    
    var offset: float = rest_dist - spring_length
    var spring_force: float = spring_strength * offset
    
    var spring_velocity: float = 0.0
    if was_grounded:
        spring_velocity = (spring_length - previous_spring_length) / delta
    # TODO: evaluate: could use different damping values for bump and rebound
    var spring_damping_force: float = spring_damping * spring_velocity

    # TODO: When back wheels are larger, e.g. the car is slightly tilted,
    #       applying the force in the spring up direction causes the car to move.
    suspension_force = (spring_force - spring_damping_force)
    # TODO: Clamp suspension_force between 0 and a max suspension force value to avoid pulling the
    #       car towards the ground and from excesively large forces destabilizing the physics.
    #       The lower limit makes updating the raycast target position (implemented above) obsolete.
    #suspension_force = clampf(
    #    spring_force - spring_damping_force,
    #    0, MAX_SPRING_FORCE)
    
    # Reject contacts that cannot reasonably support the wheel.
    var alignment: float = spring_up_direction.dot(contact_normal)

    # TODO: play around with this value
    if alignment < 0.1:
        suspension_force = 0.0
    
    # wheel_load is the component of the mass acting on this wheel  that is
    # parallel to the contact normal vector (F=m*a => m=a/F).
    var wheel_load: float = (
        max(suspension_force * maxf(alignment, 0.0), 0.0) / GRAVITY)
    var rel_wheel_load: float = (wheel_load / (car.mass/4.0))
    
    
    var suspension_force_vec: Vector3 = suspension_force * spring_up_direction
    force_vector += suspension_force_vec
    
    previous_spring_length = spring_length
    was_grounded = true

    # TODO: separate visuals from physics
    # update mesh position
    mesh.position.y = -spring_length

    DebugDraw.draw_vector(0.001 * suspension_force_vec, force_global_position)
    # ------------------------------------------------------------------------ #
    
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
    if is_braking and not is_zero_approx(brake_strength):
        var forward_force: Vector3 = -contact_forward * brake_strength * rel_wheel_load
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
    if abs(wheel_lateral) >= 4_000.0 * rel_wheel_load:
        wheel_lateral = sign(wheel_lateral) * 4_000.0 * rel_wheel_load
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
