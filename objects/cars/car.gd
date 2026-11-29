class_name Car
extends RigidBody3D


@export var wheels: Array[Wheel]
var steering_wheels: Array[Wheel]
var accelerating_wheels: Array[Wheel]
@export var model_scale: float = 1.0

@export_group("Engine")
@export var torque_curve: Curve
@export var max_rpm: float = 7_000.0
@export var acceleration: float = 20.0

@export_group("Gear Box")
@export var auto_gear_box: bool = true
@export_range(0.0, 6.0, 0.01) var gear_ratios: Array[float]
@export var final_drive_ratio: float = 4.0

@export_group("Drive Train")
@export var breaking: float = 3500.0
@export var wheel_turn_speed: float = 1.0
@export var wheel_turn_angle_curve: Curve

@export_group("Chassis")
@export var drag_coefficient: float = 0.3
@export var air_density: float = 1.293
@export var cross_section_area: float = 0.825
#@export var friction_coefficient: float = 0.05

@onready var engine_sound: AudioStreamPlayer3D = $EngineSound

signal current_car_speed
signal current_car_gear
signal current_car_wheel_angle
signal current_car_rpm
signal current_car_wheel_lateral
signal current_spring_forces


# -1 = reverse, 0 = neutral, 1+ forward
var gear: int = 1
var stay_still: bool = false

const CENTER_OF_MASS: Vector3 = Vector3(0.0, 0.16, 0.0)


func get_point_velocity(point: Vector3) -> Vector3:
    return linear_velocity + angular_velocity.cross(point - global_position)


func _is_wheel_steering(wheel: Wheel) -> bool:
    return wheel.is_steering


func _is_wheel_accelerating(wheel: Wheel) -> bool:
    return wheel.is_accelerating


func _ready() -> void:
    steering_wheels = wheels.filter(_is_wheel_steering)
    accelerating_wheels = wheels.filter(_is_wheel_accelerating)
    current_car_gear.emit(gear)
    center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
    print("mass: ", mass)
    print("center of mass: ", center_of_mass)


func _input(event: InputEvent) -> void:
    if event.is_action_pressed("shift_up"):
        _shift_up()
    elif event.is_action_pressed("shift_down"):
        _shift_down()
    elif event.is_action_pressed("action_1"):
        auto_gear_box = !auto_gear_box


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
    if stay_still:
        var forward := -state.transform.basis.z
        state.linear_velocity -= forward * state.linear_velocity.dot(forward)


func _physics_process(delta: float) -> void:
    var velocity: float = -global_basis.z.dot(linear_velocity)
    
    var speed_kmh: float = velocity * 3.6 / model_scale
    current_car_speed.emit(speed_kmh)
    
    _do_steering(velocity, delta)
    var accelerate_strength: float = _do_acceleration()
    var break_strength: float = _do_breaking(velocity)
    if stay_still:
        accelerate_strength = 0.0
    
    _do_drag(velocity)
    #_do_friction(velocity)
    
    # TODO: Implement drag and friction

    #var grounded: bool = false

    for wheel in wheels:
        wheel.force_raycast_update()
        wheel.apply_wheel_physics_to_car(
            self, accelerate_strength, break_strength, delta)
        
        #if wheel.is_colliding():
            #grounded = true
        
    current_car_wheel_lateral.emit(
        wheels.get(0).wheel_lateral, wheels.get(1).wheel_lateral,
        wheels.get(2).wheel_lateral, wheels.get(3).wheel_lateral,
        wheels.get(0).wheel_lateral_over, wheels.get(1).wheel_lateral_over,
        wheels.get(2).wheel_lateral_over, wheels.get(3).wheel_lateral_over)
    current_spring_forces.emit(
        wheels.get(0).suspension_force, wheels.get(1).suspension_force,
        wheels.get(2).suspension_force, wheels.get(3).suspension_force)
    
    #var m_mass: float = (wheels.get(0).suspension_force + wheels.get(1).suspension_force +
        #wheels.get(2).suspension_force + wheels.get(3).suspension_force) / 9.8
    #print(m_mass)
    
    
    # Move the center of mass down to make the automatically car flip upright
    #if grounded:
        #center_of_mass = CENTER_OF_MASS
    #else:
        #center_of_mass = CENTER_OF_MASS + Vector3.DOWN * 0.2


func _do_acceleration() -> float:
    var accelerate_input: float = Input.get_action_strength("accelerate")
    var accelerate_strength: float = 0.0
    
    # Calculate engine RPM based on average accelerating wheels RPM
    var wheel_rpm: float = 0.0
    for wheel in accelerating_wheels:
        wheel_rpm += wheel.rpm
    wheel_rpm /= accelerating_wheels.size()
    
    var gear_ratio_idx: int = gear if gear > 0 else 0
    assert(gear_ratio_idx >= 0 and gear_ratio_idx < gear_ratios.size())
    var engine_rpm = wheel_rpm * gear_ratios.get(gear_ratio_idx) * final_drive_ratio
    engine_sound.pitch_scale = 1.0 + (abs(engine_rpm) / max_rpm) * 1.6

    current_car_rpm.emit(engine_rpm)
    
    # Handle automatic gear box
    # TODO: refactor to use @export variables
    if auto_gear_box:
        if engine_rpm >= max_rpm - 500:
            _shift_up()
        elif gear > 1 and engine_rpm <= 3_300:
            _shift_down()
        
    
    if accelerate_input > 0 and gear != 0:
        var engine_torque: float = (
            torque_curve.sample_baked(engine_rpm)
            if engine_rpm < max_rpm else 
            0.0
        )
        accelerate_strength = sign(gear) * accelerate_input * acceleration * engine_torque
    
    return accelerate_strength


func _do_breaking(velocity: float) -> float:
    var break_input: float = Input.get_action_strength("break")
    stay_still = break_input > 0.0 and abs(velocity) <= 0.5
    if not stay_still and break_input > 0.0:
        return sign(velocity) * break_input * breaking
    return 0.0


func _do_drag(_velocity: float) -> void:
    var drag_force: float = (
        drag_coefficient * cross_section_area * air_density *
        linear_velocity.length_squared() / -2.0)
    apply_central_force(linear_velocity.normalized() * drag_force)


# TODO: Most friction comes from the wheels where things like road surface,
#       tire compound, tire presure, temperature, .. play a role in how much
#       friction is applied.
#func _do_friction(velocity: float) -> void:
    #var friction_force: float = velocity * friction_coefficient
    #apply_central_force(global_basis.z * friction_force)


func _do_steering(velocity: float, delta: float) -> void:
    assert(steering_wheels.size() > 0)

    var steering_input: float = Input.get_axis("right", "left")
    
    if is_zero_approx(steering_input):
        var wheel_rotation = move_toward(
            steering_wheels.get(0).rotation.y, 0.0, wheel_turn_speed * delta)
        for wheel in steering_wheels:
            wheel.rotation.y = wheel_rotation
    else:
        var max_wheel_turn_angle: float = steering_input * deg_to_rad(
            wheel_turn_angle_curve.sample_baked(abs(velocity)))
        #var max_wheel_turn_angle: float = steering_input * deg_to_rad(25)
        var wheel_rotation = move_toward(
            steering_wheels.get(0).rotation.y, max_wheel_turn_angle,
            wheel_turn_speed * delta)
        for wheel in steering_wheels:
            wheel.rotation.y = wheel_rotation
    
    current_car_wheel_angle.emit(steering_wheels.get(0).rotation_degrees.y)


func _shift_up() -> void:
    if gear < gear_ratios.size() - 1:
        gear += 1
        current_car_gear.emit(gear)


func _shift_down() -> void:
    if gear > -1:
        gear -= 1
        current_car_gear.emit(gear)
