class_name Car
extends RigidBody3D
## Car
##


@export var wheels: Array[Wheel]
var steering_wheels: Array[Wheel]
var driven_wheels: Array[Wheel]

@export var model_scale: float = 1.0

@export_group("Engine")
@export var torque_curve: Curve
@export var max_rpm: float = 7_000.0
@export var acceleration: float = 8.0
@export var engine_braking: float = 120.0

@export_group("Gear Box")
@export var auto_gear_box: bool = true
@export_range(0.0, 6.0, 0.01) var gear_ratios: Array[float]
@export_range(0.0, 6.0, 0.01) var final_drive_ratio: float = 4.0

@export_group("Drive Train")
@export var braking: float = 500.0

@export_group("Steering")
@export var min_wheel_turn_angle: float =  8.0
@export var max_wheel_turn_angle: float = 30.0
@export var wheel_turn_speed: float = 2.0
## Car speed in km/h at which the wheel turn angle reaches its minimum.
## For car speed up to this value, the wheel turn angle is determind by linearly
## interpolating from the maximum turn angle at 0 speed to the minimum turn
## angle at the set turn speed ref.
@export var wheel_turn_speed_ref: float = 160.0

@export_group("Chassis")
@export var drag_coefficient: float = 0.3
@export var downforce_coefficient: float = 0.2
@export var air_density: float = 1.293
@export var frontal_area: float = 0.825
@export var downforce_area: float = 0.4
@export var rotational_drag_coefficient: float = 1.0

@onready var engine_sound: AudioStreamPlayer3D = $EngineSound

signal telemetry

var speed_kmh: float = 0.0
var engine_rpm: float = 0.0
var abs_engine_rpm: float = 0.0

# -1 = reverse, 0 = neutral, 1+ forward
var gear: int = 1

var accelerate_input: float = 0.0
var steer_input: float = 0.0
var brake_input: float = 0.0

var stay_still: bool = false

var current_wheel_turn_angle: float = 0.0

var ms_to_kmh_factor: float = 3.6

const CENTER_OF_MASS: Vector3 = Vector3(0.0, 0.16, 0.0)


## Returns the velocity of a point on the car in world space.
##
## A rigid body's point velocity is the sum of its linear velocity and the
## velocity caused by its rotation:
##
##     v_point = v_center_of_mass + angular_velocity x r
##
## `world_point` must be given in global coordinates. The resulting velocity is
## also in global coordinates. Points farther from the center of mass therefore
## have an additional velocity caused by the car's rotation.
##
## WARNING: The center of mass property is not set if the center of mass mode
##          is set to CENTER_OF_MASS_MODE_AUTO. Therefore, set the center of
##          mass mode to CUSTOM for this method to work correctly.
func get_point_velocity(world_point: Vector3) -> Vector3:
    var offset: Vector3 = world_point - to_global(center_of_mass)
    return linear_velocity + angular_velocity.cross(offset)


func _is_wheel_steering(wheel: Wheel) -> bool:
    return wheel.is_steering


func _is_wheel_accelerating(wheel: Wheel) -> bool:
    return wheel.is_accelerating


func _ready() -> void:
    steering_wheels = wheels.filter(_is_wheel_steering)
    driven_wheels = wheels.filter(_is_wheel_accelerating)
    center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
    ms_to_kmh_factor = 3.6 / model_scale
    print("mass: ", mass)
    print("center of mass: ", center_of_mass)


func _input(event: InputEvent) -> void:
    if event.is_action_pressed("shift_up"):
        _shift_up()
    elif event.is_action_pressed("shift_down"):
        _shift_down()
    elif event.is_action_pressed("action_1"):
        auto_gear_box = !auto_gear_box
    elif event.is_action_pressed("action_2"):
        for wheel in wheels:
            wheel.tmp_disable_tires = !wheel.tmp_disable_tires


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
    if stay_still:
        var forward := -state.transform.basis.z
        state.linear_velocity -= forward * state.linear_velocity.dot(forward)


func _physics_process(delta: float) -> void:
    speed_kmh = linear_velocity.length() * ms_to_kmh_factor
    
    _read_inputs()
    _do_steering(delta)
    
    var accelerate_strength: float = _do_acceleration()
    var brake_strength: float = _do_braking()
    if stay_still:
        accelerate_strength = 0.0

    _do_aerodynamics()

    for wheel in wheels:
        wheel.force_raycast_update()
        wheel.apply_wheel_physics_to_car(
            self,
            accelerate_strength / float(maxi(driven_wheels.size(), 1)),
            brake_strength,
            delta)
    
    _update_telemetry()


func _read_inputs() -> void:
    accelerate_input = Input.get_action_strength("accelerate")
    steer_input = Input.get_axis("right", "left")
    brake_input = Input.get_action_strength("brake")


func _do_acceleration() -> float:
    # TODO: If engine_rpm is larger than max rpm (e.g., due to shifting down at
    #       high rpm), the engine should force the rpm to go down much quicker.
    
    var drive_torque: float = 0.0

    if driven_wheels.is_empty() or gear == 0:
        engine_rpm = 0.0
        abs_engine_rpm = 0.0
        engine_sound.pitch_scale = 1.0 + (abs_engine_rpm / max_rpm) * 1.6
        return drive_torque
    
    # Calculate engine RPM based on average accelerating wheels RPM
    var wheel_rpm: float = 0.0
    for wheel in driven_wheels:
        wheel_rpm += wheel.rpm
    wheel_rpm /= driven_wheels.size()
    
    var gear_ratio_idx: int = gear if gear > 0 else 0
    assert(gear_ratio_idx >= 0 and gear_ratio_idx < gear_ratios.size())
    engine_rpm = wheel_rpm * gear_ratios.get(gear_ratio_idx) * final_drive_ratio
    abs_engine_rpm = absf(engine_rpm)
    
    # Update engine sound pitch to match the engine rpm
    engine_sound.pitch_scale = 1.0 + (abs_engine_rpm / max_rpm) * 1.6

    # Handle automatic gear box
    # TODO: refactor to use @export variables
    if auto_gear_box:
        if engine_rpm >= max_rpm - 500:
            _shift_up()
        elif gear > 1 and engine_rpm <= 3_300:
            _shift_down()

    # Calculate drive torque:
    #   if not accelerating => drive torque = engine brake torque
    #   elif accelerating   => drive torque = engine torque
    if gear != 0 and is_zero_approx(accelerate_input):
        var engine_brake_torque: float = (
            engine_braking * clampf(abs_engine_rpm / max_rpm, 0.0, 1.0))
        var total_wheel_angular_velocity: float = 0.0
        for wheel in driven_wheels:
            total_wheel_angular_velocity += wheel.angular_velocity
        drive_torque -= (
            sign(total_wheel_angular_velocity) * engine_brake_torque)

    elif gear != 0 and accelerate_input > 0.0:
        var engine_torque: float = (
            torque_curve.sample_baked(abs_engine_rpm)
            if abs_engine_rpm < max_rpm else 0.0)
        drive_torque += (
            sign(gear) * accelerate_input * acceleration * engine_torque)
    
    return drive_torque


func _do_braking() -> float:
    # TODO: Implement hand brake
    var v: float = linear_velocity.length_squared()
    stay_still = brake_input > 0.0 and abs(v) <= 0.5
    if not stay_still and brake_input > 0.0:
        # `braking` is a brake torque, not a signed force. The wheel applies it
        # in the direction opposing its current rotation.
        return brake_input * braking
    return 0.0


func _do_aerodynamics() -> void:
    var velocity_squared: float = linear_velocity.length_squared()
    var angular_velocity_squared: float = angular_velocity.length_squared()

    if velocity_squared < 0.0001:
        return
        
    var dynamic_preassure: float = 0.5 * air_density * velocity_squared
    
    # Apply drag according to the drag equation
    var drag_force: float = (
        dynamic_preassure * drag_coefficient * frontal_area)
    apply_central_force(-linear_velocity.normalized() * drag_force)
    
    # Apply downforce according to downforce equation
    var downforce_force: float = (
        dynamic_preassure * downforce_coefficient * downforce_area)
    apply_central_force(-global_basis.y.normalized() * downforce_force)
    
    # Apply rotational drag
    var torque: float = (
        0.5 * air_density * rotational_drag_coefficient
        * angular_velocity_squared)
    apply_torque(-angular_velocity.normalized() * torque)
    
    DebugDraw.draw_vector(
        0.001 * -linear_velocity.normalized() * drag_force,
        to_global(center_of_mass))
    DebugDraw.draw_vector(
        0.001 * -global_basis.y.normalized() * downforce_force,
        to_global(center_of_mass))


func _do_steering(delta: float) -> void:
    var target_turn_angle: float = 0.0
    
    if not is_zero_approx(steer_input):
        var speed_factor: float = clampf(
            speed_kmh / wheel_turn_speed_ref,
            0.0, 1.0)
        var available_angle: float = lerpf(
            max_wheel_turn_angle,
            min_wheel_turn_angle,
            speed_factor)
        target_turn_angle = steer_input * deg_to_rad(available_angle)
        
    current_wheel_turn_angle = move_toward(
        current_wheel_turn_angle,
        target_turn_angle,
        wheel_turn_speed * delta)
            
    for wheel in steering_wheels:
        wheel.basis = (
            wheel.ray_base_basis * Basis(Vector3.UP, current_wheel_turn_angle))


func _shift_up() -> void:
    if gear < gear_ratios.size() - 1:
        gear += 1


func _shift_down() -> void:
    if gear > -1:
        gear -= 1


func _update_telemetry() -> void:
    var wheels_telemetry = []
    for wheel in wheels:
        wheels_telemetry.append({
            "f_normal": wheel.suspension_force,
            "f_forward": wheel.tire_forward_force,
            "f_lateral": wheel.tire_lateral_force,
        })
    
    telemetry.emit({
        "speed_kmh": speed_kmh,
        "gear": gear,
        "engine_rpm": abs_engine_rpm,
        "wheel_turn_angle": rad_to_deg(current_wheel_turn_angle),
        "wheels": wheels_telemetry,
    })
