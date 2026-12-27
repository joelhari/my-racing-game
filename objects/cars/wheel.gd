class_name Wheel
extends RayCast3D


@export var wheel_radius: float = 0.19
@export var wheel_inertia: float = 1.5
@export var is_steering: bool = false
@export var is_accelerating: bool = false
@export var is_braking: bool = true
@export var brake_torque_multiplier: float = 1.0

@export_group("Suspension")
@export var spring_strength: float = 40000.0
@export var spring_damping: float = 8000.0
@export var suspension_rest_dist: float = 0.3
@export var suspension_travel: float = 0.2
@export var over_extend: float = 0.2

@export_group("Tire")
# Prevents division by zero and excessive slip at low speeds.
@export var min_slip_speed: float = 2.0
@export_range(1, 32) var tire_substeps: int = 12
@export var rolling_resistance: float = 0.02
# TODO: Use value from material
@export var surface_grip: float = 1.0


@export_group("Pacejka Longitudinal")
@export var longitudinal_b: float = 10.0
@export var longitudinal_c: float = 1.9
@export var longitudinal_d: float = 2.0
@export var longitudinal_e: float = 0.97

@export_group("Pacejka Lateral")
@export var lateral_b: float = 7.0
@export var lateral_c: float = 1.3
@export var lateral_d: float = 2.0
@export var lateral_e: float = -1.0

@onready var mesh: Node3D = get_child(0)

var rpm: float = 0.0
var suspension_force: float = 0.0
var tire_forward_force: float = 0.0
var tire_lateral_force: float = 0.0

var angular_velocity: float = 0.0
var rotation_angle: float = 0.0

var spring_length: float = 0.0
var previous_spring_length: float = 0.0
var was_grounded: bool = false

var mesh_offset: Vector3 = Vector3.ZERO
var mesh_base_basis: Basis = Basis.IDENTITY
var ray_base_basis: Basis = Basis.IDENTITY

const RAD_S_TO_RPM: float = 60.0 / TAU

var tmp_disable_tires: bool = false


func _ready() -> void:
    enabled = false
    target_position = Vector3.DOWN * (
        suspension_rest_dist
        + suspension_travel
        + wheel_radius
        + over_extend)
    
    mesh_offset = Vector3(
        mesh.position.x,
        0.0,
        mesh.position.z)
    mesh_base_basis = Basis(mesh.basis)
    ray_base_basis = Basis(basis)


func apply_wheel_physics_to_car(
    car: Car,
    accelerate_strength: float,
    brake_strength: float,
    delta: float
) -> void:
    # TODO: Implement wheel not on the ground
    if not is_colliding():
        was_grounded = false
        return

    var contact_point: Vector3 = get_collision_point()
    var contact_normal: Vector3 = get_collision_normal()
    assert(contact_normal.is_normalized())
    var first_contact: bool = not was_grounded
    
    var force_vector: Vector3 = Vector3.ZERO
    var force_position: Vector3 = contact_point - car.global_position
    
    # --------- Suspension --------------------------------------------------- #
    var spring_up_direction: Vector3 = global_basis.y
    assert(spring_up_direction.is_normalized())
    
    # NOTE: Calculating ray distance using the dot product (skalares Produkt) is
    #       more efficient than using the `distance_to` method, since the
    #       `distance_to` method includes calculating a square root.
    #       However, the dot product only works if `spring_up_direction` is
    #       normalized and parallel to `(global_position - contact_point)`.
    #var ray_distance: float = global_position.distance_to(contact_point)
    var ray_distance: float = spring_up_direction.dot(
        global_position - contact_point)
    # NOTE: The spring lenght is limited by the rest distance +-travel, or 0
    spring_length = clampf(
        ray_distance - wheel_radius,
        maxf(0.0, suspension_rest_dist - suspension_travel),
        suspension_rest_dist + suspension_travel)
    
    var offset: float = suspension_rest_dist - spring_length
    var spring_force: float = spring_strength * offset
    
    var spring_velocity: float = 0.0
    if was_grounded:
        spring_velocity = (spring_length - previous_spring_length) / delta
    # TODO: evaluate: could use different damping values for bump and rebound
    var spring_damping_force: float = spring_damping * spring_velocity

    # TODO: When back wheels are larger, e.g. the car is slightly tilted,
    #       applying the force in the spring up direction causes the car to move.
    var alignment: float = spring_up_direction.dot(contact_normal)
    
    # TODO: Clamp suspension_force between 0 and a max suspension force value to
    #       avoid pulling the car towards the ground and from excesively large
    #       forces destabilizing the physics. The lower limit makes updating the
    #       raycast target position (implemented above) obsolete.
    suspension_force = (spring_force * alignment - spring_damping_force)
    #suspension_force = clampf(
    #    spring_force - spring_damping_force,
    #    0, MAX_SPRING_FORCE)

    # Reject contacts that cannot reasonably support the wheel.
    # TODO: play around with this value
    if alignment < 0.1:
        suspension_force = 0.0
    
    # wheel_load is the component of the mass acting on this wheel  that is
    # parallel to the contact normal vector (F=m*a => m=a/F).
    # TODO: check this
    var wheel_load: float = maxf(suspension_force * maxf(alignment, 0.0), 0.0)    
    
    var suspension_force_vec: Vector3 = suspension_force * contact_normal
    force_vector += suspension_force_vec

    DebugDraw.draw_vector(0.001 * suspension_force_vec, contact_point)
    
    previous_spring_length = spring_length
    was_grounded = true
    # ------------------------------------------------------------------------ #
    
    # contact_forward is the direction the wheel is pointing projected onto the
    # contact plane and contact_lateral is the sideways direction of the wheel
    # in the contact plane. They are perpendicular to each other.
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
    var wheel_velocity: Vector3 = car.get_point_velocity(contact_point)
    # The wheel forward and wheel lateral velocities are the components of the
    # wheels velocity in the contact_forward and contact_lateral directions.
    var wheel_forward_velocity: float = wheel_velocity.dot(contact_forward)
    var wheel_lateral_velocity: float = wheel_velocity.dot(contact_lateral)

    # A wheel that has just made contact has no trustworthy rotational state
    # yet.  Starting it at zero while the car is already moving creates a
    # large artificial braking slip.  From the next frame onward the tire
    # force is responsible for keeping a free-rolling wheel synchronized.
    if first_contact:
        angular_velocity = wheel_forward_velocity / maxf(wheel_radius, 0.001)
    
    # The slip angle is the angle between the wheel's rolling axis and the
    # wheels actual moving axis in the contact plane.
    # The angle is 
    # Some remarks regarding the following calculation:
    #  1. atan2(vy, vx) is equivalent to atan(vy/vx) with the difference that
    #     atan2 handles a zero denominator and preserves quadrant information.
    #     With vy/vx information is lost, e.g., atan(0/1) = atan(0/-1) = 0,
    #     where as atan2(0, 1) = 0 and atan2(0, -1) = PI.
    #  2. We only care about the angle between the rolling and moving axes,
    #     e.g., a car moving straight forward should have the same slip angle of
    #     0 as a car moving straight backwards. Thus, we use `absf(...)`.
    #  3. If the forward velocity is close to zero, even tiny lateral velocities
    #     can cause a slip angle close to 90°. Thus, as a reqularization
    #     technique we use `maxf(..., min_slip_speed)`
    var slip_angle: float = atan2(
        wheel_lateral_velocity,
        maxf(absf(wheel_forward_velocity), min_slip_speed))
    
    var f_lateral_pure: float = -_pacejka(
        slip_angle,
        lateral_b,
        lateral_c,
        lateral_d,
        lateral_e
    ) * wheel_load * surface_grip
    
    var max_f_forward: float = longitudinal_d * wheel_load * surface_grip
    var max_f_lateral: float = lateral_d * wheel_load * surface_grip

    var f_forward_sum: float = 0.0
    var f_lateral_sum: float = 0.0

    var steps: int = maxi(tire_substeps, 1)
    var sub_delta: float = delta / float(steps)

    # Drive and brake torque are per-wheel inputs.  The car passes the
    # common requested torque to every wheel, so route it here according
    # to this wheel's actual configuration.
    var wheel_drive_torque: float = (
        accelerate_strength if is_accelerating else 0.0)
    var wheel_brake_torque: float = (
        brake_strength * brake_torque_multiplier if is_braking else 0.0)
    
    # The wheels rotation dynamics are calculated in sub steps. This is to avoid
    # a oszilating 
    for i in range(steps):
        var wheel_surface_speed: float = angular_velocity * wheel_radius

        # Longitudinal slip ratio. Describes the ratio between the wheel's
        # surface speed and the speed at which the wheel is moving along the
        # ground.
        var slip_ratio: float = (
            (wheel_surface_speed - wheel_forward_velocity)
            / maxf(absf(wheel_forward_velocity), min_slip_speed))
        slip_ratio = clampf(slip_ratio, -10.0, 10.0)
        
        var effective_brake_torque: float = wheel_brake_torque
        if slip_ratio < -0.18:
            effective_brake_torque = 0.0
        elif slip_ratio < -0.12:
            effective_brake_torque *= 0.5

        var f_forward_from_slip: float = _pacejka(
            slip_ratio,
            longitudinal_b,
            longitudinal_c,
            longitudinal_d,
            longitudinal_e
        ) * wheel_load * surface_grip
        
        # Rolling resistance, smoothed near zero speed.
        var f_rolling_resistance: float = (
            rolling_resistance
            * wheel_load
            * clampf(wheel_forward_velocity / 0.5, -1.0, 1.0))
        
        var f_forward: float = f_forward_from_slip - f_rolling_resistance
        var f_lateral: float = f_lateral_pure
        
        # Combined slip: friction ellipse.
        if (max_f_forward > 0.001) and (max_f_lateral > 0.001):
            # This part limits the combined tire friction force. It holds that
            # `f_forward <= max_f_forward` and `f_lateral <= max_f_lateral`.
            # utilization can be interpreted as the length of the vector formed
            # by (f_forward / max_f_forward, f_lateral / max_f_lateral) and if
            # it's larger than 1, the combined tire friction force exeed the
            # physical maximum friction force that can be produced by the tire.
            var utilization: float = sqrt(
                pow(f_forward / max_f_forward, 2.0)
                + pow(f_lateral / max_f_lateral, 2.0))

            # Scale the friction forces to make the combined tire friction force
            # not exeed it's physical maximum.
            if utilization > 1.0:
                f_forward /= utilization
                f_lateral /= utilization
        else:
            f_forward = 0.0
            f_lateral = 0.0

        _integrate_rotation(
            wheel_drive_torque,
            effective_brake_torque,
            f_forward_from_slip,
            sub_delta)
        
        f_forward_sum += f_forward
        f_lateral_sum += f_lateral
    
    # Average the substep forces before applying them.
    tire_forward_force = f_forward_sum / float(steps)
    tire_lateral_force = f_lateral_sum / float(steps)

    var tire_force: Vector3 = (
        contact_forward * tire_forward_force
        + contact_lateral * tire_lateral_force)

    if not tmp_disable_tires:
        force_vector += tire_force
    
    DebugDraw.draw_vector(0.001 * contact_forward * tire_forward_force, contact_point)
    DebugDraw.draw_vector(0.001 * contact_lateral * tire_lateral_force, contact_point)

    car.apply_force(force_vector, force_position)
    DebugDraw.draw_vector(0.001 * force_vector, contact_point, Color.AQUAMARINE)
    
    _update_mesh(delta)


func _update_mesh(delta: float) -> void:
    assert(mesh != null)

    rotation_angle = fposmod(rotation_angle - angular_velocity * delta, TAU)

    mesh.position = mesh_offset + Vector3.DOWN * spring_length
    mesh.basis = Basis(Vector3.RIGHT, rotation_angle) * mesh_base_basis


func _integrate_rotation(
    drive_torque: float,
    braking_torque: float,
    longitudinal_force: float,
    delta: float
) -> void:
    # The tire force creates a reaction torque on the wheel.
    var reaction_torque: float = -longitudinal_force * wheel_radius
    var net_torque: float = drive_torque + reaction_torque
    var angular_acceleration: float = net_torque / maxf(wheel_inertia, 0.01)
    angular_velocity += angular_acceleration * delta

    # Brakes oppose rotation without reversing the wheel.
    var brake_deceleration: float = braking_torque / maxf(wheel_inertia, 0.01)
    angular_velocity = move_toward(
        angular_velocity,
        0.0,
        brake_deceleration * delta)
    
    rpm = angular_velocity * RAD_S_TO_RPM


## Implements the Pacejka Magic Formula:
##
##     y(s) = D * sin(C * arctan(B * s - E * (B * s - arctan(B * s))))
func _pacejka(
    slip: float,
    b: float,
    c: float,
    d: float,
    e: float
) -> float:
    var bs: float = b * slip
    return d * sin(c * atan(bs - e * (bs - atan(bs))))
