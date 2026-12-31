"""Names of other engines and languages that people and models write by mistake, and what to use here.

The first word is what './bouldercat api' looks up; after a semicolon comes how to use it. Written from what is publicly known
of those engines. tests/test_tools.py looks up every answer in the engine.
"""

from __future__ import annotations

import re

# Functions that those engines call by themselves. Here nothing does.
UNITY_CALLS = {
    "Awake": "Node._init", "Start": "Node._ready", "Update": "Node._process", "LateUpdate": "Node._process; with a higher process_priority", "FixedUpdate": "Node._physics_process", "OnEnable": "Node._enter_tree",
    "OnDisable": "Node._exit_tree", "OnDestroy": "Node._exit_tree", "OnGUI": "CanvasItem._draw", "OnCollisionEnter": "RigidBody3D.body_entered; a signal, with contact_monitor on", "OnCollisionExit": "RigidBody3D.body_exited",
    "OnCollisionEnter2D": "RigidBody2D.body_entered; a signal, with contact_monitor on", "OnCollisionExit2D": "RigidBody2D.body_exited", "OnTriggerEnter": "Area3D.body_entered; a signal", "OnTriggerExit": "Area3D.body_exited; a signal",
    "OnTriggerEnter2D": "Area2D.body_entered; a signal", "OnTriggerExit2D": "Area2D.body_exited; a signal", "OnTriggerStay": "Area3D.get_overlapping_bodies", "OnTriggerStay2D": "Area2D.get_overlapping_bodies",
    "OnMouseDown": "CollisionObject3D.input_event; a signal", "OnMouseEnter": "CollisionObject3D.mouse_entered; a signal", "OnMouseExit": "CollisionObject3D.mouse_exited; a signal", "OnBecameVisible": "VisibleOnScreenNotifier3D.screen_entered; a signal",
    "OnBecameInvisible": "VisibleOnScreenNotifier3D.screen_exited; a signal", "OnApplicationQuit": "Node.NOTIFICATION_WM_CLOSE_REQUEST; in _notification(what)", "OnValidate": "Object._validate_property; or a set: behind an @export var",
}
UNREAL_CALLS = {
    "BeginPlay": "Node._ready", "EndPlay": "Node._exit_tree", "Tick": "Node._process", "ReceiveBeginPlay": "Node._ready", "ReceiveTick": "Node._process", "NotifyHit": "RigidBody3D.body_entered", "NotifyActorBeginOverlap": "Area3D.body_entered", "OnComponentBeginOverlap": "Area3D.body_entered", "OnComponentEndOverlap": "Area3D.body_exited",
    "OnComponentHit": "RigidBody3D.body_entered", "SetupPlayerInputComponent": "Node._unhandled_input",
}
UNITY = {
    # Classes.
    "MonoBehaviour": "Node; a script begins with extends and the class of its node", "GameObject": "Node", "Component": "Node; what is a component there is a child node here",
    "ScriptableObject": "Resource; class_name and @export var make it a file of its own", "Prefab": "PackedScene; preload(\"res://enemy.tscn\")", "RectTransform": "Control",
    "Rigidbody": "RigidBody3D", "Rigidbody2D": "RigidBody2D", "CharacterController": "CharacterBody3D", "Collider": "CollisionShape3D", "Collider2D": "CollisionShape2D",
    "BoxCollider": "BoxShape3D; as the shape of a CollisionShape3D", "SphereCollider": "SphereShape3D; as the shape of a CollisionShape3D", "CapsuleCollider": "CapsuleShape3D; as the shape of a CollisionShape3D",
    "MeshCollider": "ConcavePolygonShape3D; as the shape of a CollisionShape3D", "BoxCollider2D": "RectangleShape2D; as the shape of a CollisionShape2D",
    "CircleCollider2D": "CircleShape2D; as the shape of a CollisionShape2D", "PolygonCollider2D": "CollisionPolygon2D", "Collision2D": "KinematicCollision2D", "WheelCollider": "VehicleWheel3D",
    "SpriteRenderer": "Sprite2D", "MeshRenderer": "MeshInstance3D", "MeshFilter": "MeshInstance3D.mesh", "SkinnedMeshRenderer": "MeshInstance3D", "LineRenderer": "Line2D", "ParticleSystem": "GPUParticles3D",
    "Renderer": "GeometryInstance3D", "Animator": "AnimationTree; or AnimationPlayer.play() for a single clip", "Tilemap": "TileMapLayer", "AudioSource": "AudioStreamPlayer", "AudioClip": "AudioStream",
    "AudioMixer": "AudioServer; the volume of a bus", "NavMeshAgent": "NavigationAgent3D", "NavMeshSurface": "NavigationRegion3D", "NavMeshObstacle": "NavigationObstacle3D",
    "Canvas": "CanvasLayer", "TextMeshPro": "Label3D", "TextMeshProUGUI": "Label", "TMP_Text": "Label", "Text": "Label", "TMP_InputField": "LineEdit", "InputField": "LineEdit", "TMP_Dropdown": "OptionButton",
    "Dropdown": "OptionButton", "Toggle": "CheckBox", "ScrollRect": "ScrollContainer", "RawImage": "TextureRect", "HorizontalLayoutGroup": "HBoxContainer",
    "VerticalLayoutGroup": "VBoxContainer", "GridLayoutGroup": "GridContainer", "PlayerPrefs": "ConfigFile; or BcSave for a whole game", "SceneManager": "SceneTree.change_scene_to_file; get_tree().change_scene_to_file(\"res://level.tscn\")",
    "Physics": "PhysicsDirectSpaceState3D; or a RayCast3D as a child node", "Physics2D": "PhysicsDirectSpaceState2D; or a RayCast2D as a child node", "RaycastHit": "RayCast3D", "LayerMask": "CollisionObject3D.collision_mask",
    "ForceMode": "RigidBody3D.apply_central_impulse; for one push, and apply_central_force() in every _physics_process()", "Resources": "@GDScript.load", "Application": "Engine; or OS and get_tree()", "Screen": "DisplayServer",
    "Addressables": "ResourceLoader.load_threaded_request", "UnityEvent": "Signal; signal hit(damage: int), and hit.emit(3)", "Mathf": "@GlobalScope.lerp; the functions have no class: lerp(), clampf(), sin(), absf()",
    "KeyCode": "@GlobalScope.KEY_SPACE; but an input action is better: ./bouldercat input <project> jump --keys Space", "AnimationCurve": "Curve", "Debug": "@GlobalScope.print; also push_warning() and push_error()",
    # Functions and properties.
    "gameObject": "Node; the script is on the node itself: self", "Instantiate": "PackedScene.instantiate; var enemy := scene.instantiate(), and then add_child(enemy)", "Destroy": "Node.queue_free", "DestroyImmediate": "Object.free",
    "DontDestroyOnLoad": "Node; make it an autoload in project.godot, those stay", "GetComponent": "Node.get_node; $Name is the child with that name", "TryGetComponent": "Node.get_node_or_null", "GetComponentInChildren": "Node.find_child",
    "GetComponentsInChildren": "Node.find_children", "GetComponentInParent": "Node.get_parent", "AddComponent": "Node.add_child", "GetChild": "Node.get_child", "SetParent": "Node.reparent", "SetActive": "CanvasItem.visible; and process_mode = PROCESS_MODE_DISABLED to stop it",
    "activeSelf": "CanvasItem.visible", "FindObjectOfType": "SceneTree.get_first_node_in_group", "FindObjectsOfType": "SceneTree.get_nodes_in_group", "FindGameObjectWithTag": "SceneTree.get_first_node_in_group", "FindWithTag": "SceneTree.get_first_node_in_group",
    "FindGameObjectsWithTag": "SceneTree.get_nodes_in_group", "CompareTag": "Node.is_in_group", "tag": "Node.is_in_group; is_in_group(\"enemies\")", "SendMessage": "Object.call", "BroadcastMessage": "Node.propagate_call", "Invoke": "SceneTree.create_timer; await get_tree().create_timer(2.0).timeout",
    "InvokeRepeating": "Timer", "StartCoroutine": "SceneTree.create_timer; every function can wait: await get_tree().create_timer(1.0).timeout", "WaitForSeconds": "SceneTree.create_timer; await get_tree().create_timer(1.0).timeout",
    "WaitForEndOfFrame": "SceneTree.process_frame; await get_tree().process_frame", "WaitForFixedUpdate": "SceneTree.physics_frame; await get_tree().physics_frame", "LoadScene": "SceneTree.change_scene_to_file", "LoadSceneAsync": "ResourceLoader.load_threaded_request",
    "deltaTime": "Node.get_process_delta_time; it is the parameter of _process(delta)", "fixedDeltaTime": "Node.get_physics_process_delta_time; it is the parameter of _physics_process(delta)", "timeScale": "Engine.time_scale", "GetAxisRaw": "Input.get_axis",
    "GetKey": "Input.is_action_pressed", "GetKeyDown": "Input.is_action_just_pressed", "GetKeyUp": "Input.is_action_just_released", "GetButton": "Input.is_action_pressed", "GetButtonDown": "Input.is_action_just_pressed", "GetButtonUp": "Input.is_action_just_released",
    "GetMouseButton": "Input.is_mouse_button_pressed", "GetMouseButtonDown": "Input.is_action_just_pressed; with an action that has a mouse button", "mousePosition": "Viewport.get_mouse_position; or get_global_mouse_position() in 2D", "ScreenToWorldPoint": "Camera3D.project_position",
    "ScreenPointToRay": "Camera3D.project_ray_origin; and project_ray_normal()", "WorldToScreenPoint": "Camera3D.unproject_position", "localPosition": "Node3D.position", "localScale": "Node3D.scale", "localRotation": "Node3D.quaternion", "eulerAngles": "Node3D.rotation_degrees",
    "localEulerAngles": "Node3D.rotation_degrees", "lossyScale": "Node3D.scale", "LookAt": "Node3D.look_at", "TransformPoint": "Node3D.to_global", "InverseTransformPoint": "Node3D.to_local", "AddForce": "RigidBody3D.apply_central_force", "AddTorque": "RigidBody3D.apply_torque",
    "MovePosition": "CharacterBody3D.move_and_slide", "SimpleMove": "CharacterBody3D.move_and_slide", "isGrounded": "CharacterBody3D.is_on_floor", "angularVelocity": "RigidBody3D.angular_velocity", "isKinematic": "RigidBody3D.freeze", "useGravity": "RigidBody3D.gravity_scale",
    "isTrigger": "Area3D; an Area3D instead of a body", "Raycast": "PhysicsDirectSpaceState3D.intersect_ray; or a RayCast3D as a child node", "OverlapSphere": "PhysicsDirectSpaceState3D.intersect_shape", "sqrMagnitude": "Vector3.length_squared", "magnitude": "Vector3.length", "SetTrigger": "AnimationNodeStateMachinePlayback.travel", "PlayOneShot": "AudioStreamPlayer.play",
    "SmoothDamp": "@GlobalScope.lerp; lerpf(from, to, 1.0 - exp(-speed * delta))", "MoveTowards": "@GlobalScope.move_toward; vectors have move_toward() too", "RotateTowards": "@GlobalScope.rotate_toward", "Clamp01": "@GlobalScope.clampf; clampf(x, 0.0, 1.0)", "LerpAngle": "@GlobalScope.lerp_angle", "InverseLerp": "@GlobalScope.inverse_lerp",
    "PerlinNoise": "FastNoiseLite", "Euler": "Basis.from_euler; or set rotation of the node, in radians", "Range": "@GlobalScope.randf_range; or randi_range() for whole numbers", "LogFormat": "@GlobalScope.print; print(\"%d\" % number)", "Log": "@GlobalScope.print", "ToJson": "JSON.stringify", "Quit": "SceneTree.quit; get_tree().quit()", "FromJson": "JSON.parse_string", "persistentDataPath": "OS.get_user_data_dir; files there begin with user://", "targetFrameRate": "Engine.max_fps", "SerializeField": "@GDScript.@export; @export var speed := 5.0",
    "RequireComponent": "Node._get_configuration_warnings", "ExecuteInEditMode": "@GDScript.@tool", "SetFloat": "ConfigFile.set_value", "SetInt": "ConfigFile.set_value", "SetString": "ConfigFile.set_value", "LogError": "@GlobalScope.push_error", "LogWarning": "@GlobalScope.push_warning",
}
UNREAL = {
    "AActor": "Node3D", "AGameModeBase": "Node; an autoload in project.godot, or the root of the main scene", "AGameMode": "Node; an autoload in project.godot, or the root of the main scene", "UGameInstance": "Node; an autoload in project.godot", "APawn": "CharacterBody3D", "ACharacter": "CharacterBody3D",
    "APlayerController": "Input", "AAIController": "NavigationAgent3D; and BcStateTree", "UActorComponent": "Node; a child node", "USceneComponent": "Node3D", "UStaticMeshComponent": "MeshInstance3D", "USkeletalMeshComponent": "Skeleton3D", "UStaticMesh": "Mesh", "UBoxComponent": "CollisionShape3D",
    "USphereComponent": "CollisionShape3D", "UCapsuleComponent": "CollisionShape3D", "UCharacterMovementComponent": "CharacterBody3D.move_and_slide", "UProjectileMovementComponent": "CharacterBody3D.move_and_collide", "USpringArmComponent": "SpringArm3D", "UCameraComponent": "Camera3D", "UPointLightComponent": "OmniLight3D",
    "UAudioComponent": "AudioStreamPlayer3D", "USoundBase": "AudioStream", "UNiagaraComponent": "GPUParticles3D", "UNiagaraSystem": "GPUParticles3D", "UUserWidget": "Control", "UTextBlock": "Label", "UProgressBar": "ProgressBar", "UDataTable": "Resource; or a .json file", "UDataAsset": "Resource", "USaveGame": "ConfigFile; or BcSave for a whole game",
    "UGameplayStatics": "SceneTree; get_tree() has most of it", "UKismetMathLibrary": "@GlobalScope.lerp; the functions have no class", "UWorld": "SceneTree", "TSubclassOf": "PackedScene", "UMaterialInstanceDynamic": "ShaderMaterial.set_shader_parameter", "FVector": "Vector3", "FVector2D": "Vector2", "FRotator": "Vector3; rotation of a node, in radians",
    "FQuat": "Quaternion", "FTransform": "Transform3D", "FString": "String", "FName": "StringName", "FText": "String; with tr()", "FColor": "Color", "FLinearColor": "Color", "FHitResult": "KinematicCollision3D", "FTimerHandle": "Timer", "FMath": "@GlobalScope.lerp; the functions have no class: lerp(), clampf(), randf_range()", "TArray": "Array", "TMap": "Dictionary",
    "TSet": "Dictionary", "UPROPERTY": "@GDScript.@export; @export var speed := 5.0", "UFUNCTION": "Object.call; a function needs no mark, and @rpc is for networks", "UCLASS": "GDScript; class_name Enemy, and extends", "UE_LOG": "@GlobalScope.print; also push_warning() and push_error()", "GEngine": "Engine",
    "GetWorld": "Node.get_tree; or get_world_3d() for physics", "SpawnActor": "PackedScene.instantiate; and then add_child()", "CreateDefaultSubobject": "Node.add_child", "GetActorLocation": "Node3D.global_position", "SetActorLocation": "Node3D.global_position",
    "GetActorRotation": "Node3D.global_rotation", "SetActorRotation": "Node3D.global_rotation", "GetActorForwardVector": "Node3D.global_basis; -global_basis.z is forward", "AddActorWorldOffset": "Node3D.global_translate", "AddMovementInput": "CharacterBody3D.velocity", "LaunchCharacter": "CharacterBody3D.velocity", "GetCharacterMovement": "CharacterBody3D",
    "LineTraceSingleByChannel": "PhysicsDirectSpaceState3D.intersect_ray", "SweepSingleByChannel": "PhysicsDirectSpaceState3D.cast_motion", "GetAllActorsOfClass": "SceneTree.get_nodes_in_group", "GetPlayerPawn": "SceneTree.get_first_node_in_group", "GetPlayerCharacter": "SceneTree.get_first_node_in_group", "OpenLevel": "SceneTree.change_scene_to_file",
    "PlaySoundAtLocation": "AudioStreamPlayer3D.play", "SpawnSystemAtLocation": "GPUParticles3D.restart", "ApplyDamage": "Object.call; a function of your own: target.take_damage(10)", "SetTimer": "SceneTree.create_timer", "GetDeltaSeconds": "Node.get_process_delta_time", "AddImpulse": "RigidBody3D.apply_central_impulse", "SetSimulatePhysics": "RigidBody3D.freeze",
    "SetActorHiddenInGame": "Node3D.visible", "SetActorEnableCollision": "CollisionShape3D.disabled", "SetActorTickEnabled": "Node.set_process", "AddDynamic": "Signal.connect", "BindAction": "Input.is_action_just_pressed", "BindAxis": "Input.get_axis", "PlayAnimMontage": "AnimationPlayer.play",
}
ENGINES = {"Unity": {**UNITY, **UNITY_CALLS}, "Unreal": {**UNREAL, **UNREAL_CALLS}}
# Words of other languages. These are answers as they are, not names to look up.
LANGUAGE = {
    "None": "null", "nil": "null", "nullptr": "null", "NULL": "null", "undefined": "null", "True": "true", "False": "false", "this": "self", "Console": "print()", "console": "print()", "printf": "print(\"%d\" % number)", "println": "print()",
    "isinstance": "thing is Enemy", "setTimeout": "await get_tree().create_timer(1.0).timeout", "enumerate": "for i in list.size():", "zip": "for i in list.size():", "sum": "list.reduce(func(a, b): return a + b, 0)", "sorted": "list.duplicate(), and then sort()", "reversed": "list.duplicate(), and then reverse()", "sleep": "await get_tree().create_timer(1.0).timeout",
    "Math": "the functions have no class: floor(), maxf(), sin()", "math": "the functions have no class: floor(), maxf(), sin()", "std": "nothing of the kind is needed", "parseInt": "int(text)", "parseFloat": "float(text)", "Random": "randf_range() or randi_range()", "random": "randf(), randf_range() or randi_range()", "List": "Array[int]", "dict": "Dictionary", "list": "Array", "Dict": "Dictionary",
    "tuple": "Array", "string": "String", "double": "float", "boolean": "bool", "Exception": "there are no exceptions: give an Error or null back, and look at that", "HashMap": "Dictionary", "HashSet": "Dictionary", "Vec2": "Vector2", "Vec3": "Vector3", "vec2": "Vector2", "vec3": "Vector3", "int32": "int", "float32": "float",
}
# What is called otherwise in a text, a list or a dictionary.
MEMBERS = {
    "String": {"Length": "length()", "size": "length()", "upper": "to_upper()", "lower": "to_lower()", "ToUpper": "to_upper()", "ToLower": "to_lower()", "toUpperCase": "to_upper()", "toLowerCase": "to_lower()", "strip": "strip_edges()", "trim": "strip_edges()", "Trim": "strip_edges()", "startswith": "begins_with()", "StartsWith": "begins_with()", "startsWith": "begins_with()",
               "endswith": "ends_with()", "EndsWith": "ends_with()", "endsWith": "ends_with()", "Contains": "contains()", "includes": "contains()", "Substring": "substr()", "substring": "substr()", "slice": "substr()", "Split": "split()", "Replace": "replace()", "IndexOf": "find()", "indexOf": "find()", "zfill": "pad_zeros()", "isdigit": "is_valid_int()", "charAt": "text[i]", "ToString": "str(value)", "Format": "format()"},
    "Array": {"length": "size()", "Length": "size()", "Count": "size()", "push": "append()", "Add": "append()", "add": "append()", "extend": "append_array()", "AddRange": "append_array()", "concat": "list + other", "Remove": "erase()", "remove": "erase(value) or remove_at(index)", "RemoveAt": "remove_at()", "splice": "remove_at()", "del": "remove_at()", "pop": "pop_back() or pop_front()", "shift": "pop_front()",
              "unshift": "push_front()", "Contains": "has()", "contains": "has()", "includes": "has()", "indexOf": "find()", "IndexOf": "find()", "index": "find()", "Clear": "clear()", "Sort": "sort()", "Reverse": "reverse()", "forEach": "for item in list:", "some": "any()", "every": "all()", "join": "\", \".join(list)", "Where": "filter()", "Select": "map()", "Any": "any()", "First": "front()", "Last": "back()", "random": "pick_random()", "empty": "is_empty()"},
    "Dictionary": {"Count": "size()", "length": "size()", "Length": "size()", "ContainsKey": "has()", "contains": "has()", "has_key": "has()", "hasOwnProperty": "has()", "Keys": "keys()", "Values": "values()", "items": "for key in dictionary: and dictionary[key]", "Add": "dictionary[key] = value", "push": "dictionary[key] = value", "Remove": "erase()", "remove": "erase()", "delete": "erase()", "pop": "erase()", "TryGetValue": "get(key, default)", "update": "merge()", "empty": "is_empty()", "Clear": "clear()"},
    "Transform3D": {"position": "position or global_position of the node itself, without transform", "forward": "-basis.z", "right": "basis.x", "up": "basis.y", "rotation": "rotation of the node itself, without transform", "scale": "scale of the node itself, without transform", "localPosition": "position of the node itself, without transform", "Translate": "translate() of the node itself", "Rotate": "rotate() of the node itself", "LookAt": "look_at() of the node itself"},
    "Transform2D": {"position": "position or global_position of the node itself, without transform", "rotation": "rotation of the node itself, without transform", "scale": "scale of the node itself, without transform", "right": "x", "up": "-y"},
}
for _kind in ("Vector2", "Vector3"):
    MEMBERS[_kind] = {"magnitude": "length()", "sqrMagnitude": "length_squared()", "Distance": "a.distance_to(b)", "Lerp": "a.lerp(b, 0.5)", "Dot": "a.dot(b)", "Cross": "a.cross(b)", "Angle": "a.angle_to(b)", "Normalize": "normalized()", "normalize": "normalized()", "MoveTowards": "move_toward()", "Project": "project()", "Reflect": "bounce()"}

# A line that is written as in another language: what fits in it, and how it goes here. The first that fits counts.
LINES = [
    (r"^\s*(using|import|from|#include|include|require)\b", "Nothing has to be imported: the classes of the engine and every class_name are known. For a file: const Enemy := preload(\"res://enemy.tscn\")."),
    (r"^\s*\[\s*[A-Z]\w*(\(.*\))?\s*\]", "This is an annotation here, on the line itself: @export var speed := 5.0."),
    (r"^\s*(def|function|fn|fun|sub)\b", "A function begins with func: func hit(damage: int) -> void:"),
    (r"^\s*((public|private|protected|internal|virtual|override|async)\s+)*(void|IEnumerator)\s+\w+\s*\(", "A function begins with func, and ends with a colon: func hit(damage: int) -> void:. What belongs to it is one tab further in, without { }."),
    (r"^\s*(public|private|protected|internal|virtual|override|abstract|readonly|sealed|let|mut|auto|final)\b", "Everything is public. A variable is var speed := 5.0, a function func hit(damage: int) -> void:, and @export var shows it in the scene."),
    (r"^\s*(class|struct|interface)\s+\w+.*(\{|\(.*\)\s*:|:\s*\w+)", "The whole file is the class: class_name Enemy, and extends CharacterBody2D on the next line."),
    (r"^\s*//|^\s*/\*|;\s*//|[\w)]\s+//\s", "A comment begins with #."),
    (r"\bfor\s*\(|\bforeach\b", "for i in 3: or for enemy in enemies:"),
    (r"\belse\s+if\b|\belseif\b|\belsif\b", "elif condition:"),
    (r"\b(switch)\b|^\s*case\b", "match value: with 1:, 2, 3: and _: for the rest below it, one tab further in. No break is needed."),
    (r"^\s*do\b", "while true: with if done: break at the end."),
    (r"^\s*(try|catch|except|finally|throw|raise)\b", "There are no exceptions. A function gives an Error or null back: look at that, and tell with push_error()."),
    (r"\w\s*(\+\+|--)(?!\w)|(\+\+|--)\w", "a += 1 or a -= 1."),
    (r"(?<![\w\"'])f[\"']", "\"%s has %d\" % [name, count], or \"{name}\".format({\"name\": name})."),
    (r"\$\"", "\"%s has %d\" % [name, count], or \"{name}\".format({\"name\": name})."),
    (r"\bnew\s+\w", "Enemy.new() makes an object. A scene is made with scene.instantiate()."),
    (r"\blambda\b|=>", "func(x): return x + 1"),
    (r"\[.+\bfor\b.+\bin\b.+\]", "list.map(func(x): return x * 2), or list.filter(func(x): return x > 0)."),
    (r"[!=]==", "== and != are enough."),
    (r"\bif\b.*\bthen\b", "if condition: with what belongs to it below, one tab further in."),
    (r"\?.*:", "a if condition else b"),
    (r"^\s*(int|float|double|bool|string|String|Vector[23]|const\s+\w+)\s+\w+\s*(=|;|$)", "var speed: float = 5.0, or var speed := 5.0."),
    (r"\b\d+(\.\d+)?f\b", "5.0, without the f."),
    (r"\{\s*$|^\s*\}", "No { }: the line ends with a colon, and what belongs to it is below, one tab further in."),
    (r"^\s*print\s+[\"'\w]", "print(\"text\")"),
    (r"^\s*(static\s+)?func\b[^:]*$|^\s*(static\s+)?func\b.*\)\s*(->\s*[\w\[\], .]+?)?\s*$|^\s*(if|elif|while|for|else|match)\b[^:]*$", "The line has to end with a colon."),
]


def snake(name: str) -> str:
    """moveAndSlide and MoveAndSlide as they are written here: move_and_slide."""
    return re.sub(r"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", "_", name).lower()


def answer(name: str) -> tuple[str, str, str] | None:
    """The engine that a name is of, what to look up here, and how to use that."""
    for engine, names in ENGINES.items():
        if name in names:
            now, _, how = names[name].partition("; ")
            return engine, now, how
    return None


def told(name: str) -> str:
    """The same in one sentence."""
    found = answer(name)
    if found:
        engine, now, how = found
        return f"{name} is a name of {engine}. Here it is {now.replace('@GlobalScope.', '').replace('@GDScript.', '')}" + (f"{',' if how.startswith(('or ', 'and ', 'with ', 'in ')) else ':'} {how}." if how else ".")
    return f"In GDScript that is: {LANGUAGE[name]}." if name in LANGUAGE else ""
