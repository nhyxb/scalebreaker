extends RefCounted
## Shipped VRM files use the same decoder and retargeting as player imports.

const Loader := preload("res://scenes/vrm_loader.gd")
const VrmSkin := preload("res://scenes/vrm_skin.gd")
const SnowFox := preload("res://scenes/snow_fox_skin.gd")
const DIRECTORY := "res://assets/characters/vrm/"
const DEFAULT := &"Snow Fox"
# Crown measurements in source model space, taken from indexed head/scalp geometry.
# A zero override keeps Snow Fox's established fit to its original silhouette.
const SKINS := {
	&"Snow Fox": ["snow_fox.vrm", 0.0],
	&"つらら": ["tsurara.vrm", 1.286142],
	&"witch": ["witch.vrm", 1.512303],
	&"nekomimi": ["nekomimi.vrm", 1.433454],
}

static var _avatars: Dictionary[StringName, Loader.Avatar] = {}
static var _resources: Dictionary[StringName, VrmSkin.SharedResources] = {}


static func create(skin_name: StringName) -> VrmSkin:
	if not SKINS.has(skin_name):
		return null
	var entry: Array = SKINS[skin_name]
	if not _avatars.has(skin_name):
		var avatar := Loader.decode(Loader.read(DIRECTORY.path_join(entry[0])))
		if avatar.scene == null:
			push_error("Built-in VRM %s: %s" % [skin_name, avatar.error])
			return null
		_avatars[skin_name] = avatar
		_resources[skin_name] = VrmSkin.SharedResources.new()
	var skin := SnowFox.new() if skin_name == DEFAULT else VrmSkin.new()
	skin.avatar = _avatars[skin_name]
	skin.shared_resources = _resources[skin_name]
	skin.crown_height = entry[1]
	skin.name = skin_name
	return skin
