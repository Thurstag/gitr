-- Copyright 2026-2026 GITR contributors
-- Licensed under Apache License 2.0 or any later version
-- Refer to the LICENSE file included.

require "third_party\\zone\\zone"
require "third_party\\DirectXMath\\directxmath"

local ac_ghost = require("shared/sim/ghost")

-- Override the bit library because the interpreter used by CSP does not support Lua 5.2 bit32 functions
zone.bit = bit

local logs = ""
---@param text string
local function log(text)
    if #logs ~= 0 then
        logs = logs .. "\n"
    end

    logs = logs .. os.date("%T", os.time()) .. " - " .. text
end

---@class Ghosts
---@field store fun(self: Ghosts, ghost: zone.Ghost): integer
---@field restore fun(self: Ghosts, key: integer, ghost: zone.Ghost): zone.Ghost
---@field get fun(self: Ghosts, key: integer): zone.Ghost?

---@class GhostsMetaTable : Ghosts
local GhostsMetaTable = {
    store = function (self, ghost)
        -- Reuse the same key for the same ghost
        local id = ghost.driver_name .. "/" .. ghost.car_id .. "/" .. ghost.lap_time_ms
        local key = self[id]
        if key ~= nil then
            return key
        end

        key = #self + 1
        self[key] = ghost
        self[id] = key

        return key
    end,
    restore = function(self, key, ghost)
        self[key] = ghost

        return ghost
    end,
    get = function (self, key)
        return self[key]
    end
}
GhostsMetaTable.__index = GhostsMetaTable

---@type Ghosts
local session_ghosts = setmetatable({}, GhostsMetaTable)

---@class CurrentGhostStream
---@field key integer

---@return CurrentGhostStream
local function CurrentGhostStream()
    return ac.ReplayStream({ ac.StructItem.key("gitr.current_ghost"), key = ac.StructItem.int32() })
end

local READ = 0
local WRITE = 1

---@overload fun(mode: `READ`, key: integer): string?
---@overload fun(mode: `WRITE`, key: integer, file: string)
local function do_on_ghost_file_replay_blob(mode, key, file)
    key = "gitr.ghost_file." .. key

    if mode == READ then
        return ac.readReplayBlob(key)
    end

    if mode == WRITE then
        ac.writeReplayBlob(key, file)
    end
end

---@param path string
local function save_ghost(path)
    local file = io.open(path, "rb")
    if file == nil then
        log("failed to open the ghost file: " .. path)
        return
    end

    local parsed, ghost_or_error = pcall(zone.parse, file)
    file:close()

    if !parsed then
        log("failed to parse the ghost file: " .. path .. " (cause: " .. ghost_or_error .. ")")
        return
    end

    local saved, key = pcall(function()
        local key = session_ghosts:store(ghost_or_error)

        file = io.open(path, "rb")
        if file == nil then
            log("failed to open the ghost file: " .. path)
            return nil
        end
        local written, err = pcall(function() do_on_ghost_file_replay_blob(WRITE, key, file:read("*a")) end)
        file:close()

        if !written then
            log("failed to save the ghost file in the replay file (cause: " .. err .. ")")
            return nil
        end

        return key
    end)

    if saved and key ~= nil then
        CurrentGhostStream().key = key
        log(ghost_or_error.car_id .. " saved in replay (id: " .. key .. ")")
    end
end

---@param matrix mat4x4
---@param matrix_key string
---@param ghost_frame zone.GhostFrame
---@param frame number
---@param frame_index integer
---@param next_ghost_frame zone.GhostFrame?
---@param parent_transform mat4x4
---@param offset? vec3
---@param next_offset? vec3
local function apply_transform_matrix(matrix, matrix_key, ghost_frame, frame, frame_index, next_ghost_frame, parent_transform, offset, next_offset)
    matrix.look:set(zone.look_vector_of(ghost_frame[matrix_key]))
    matrix.up:set(zone.up_vector_of(ghost_frame[matrix_key]))
    matrix.side:set(zone.side_vector_of(ghost_frame[matrix_key]))

    matrix.position = vec3(zone.position_of(ghost_frame[matrix_key]))
    if offset ~= nil then
        matrix.position:add(offset)
    end

    local interpolation = math.abs(frame - frame_index)
    if next_ghost_frame ~= nil then
        local next_position = vec3(zone.position_of(next_ghost_frame[matrix_key]))
        if next_offset ~= nil then
            next_position:add(next_offset)
        end
        matrix.position:lerp(next_position, interpolation)
    end

    local rotation_quaternion = directxmath.quat_from_transform_matrix(ghost_frame[matrix_key])
    if next_ghost_frame ~= nil then
        rotation_quaternion:slerp(directxmath.quat_from_transform_matrix(next_ghost_frame[matrix_key]), interpolation)
    end
    local rotation_matrix = directxmath.transform_matrix_from_quat(rotation_quaternion)
    matrix.look = rotation_matrix.look
    matrix.up = rotation_matrix.up
    matrix.side = rotation_matrix.side

    --- Convert into a local transform matrix
    matrix.position:sub(parent_transform.position)
    matrix:mulSelf(mat4x4(
        vec4(parent_transform.row1.x, parent_transform.row2.x, parent_transform.row3.x, 0.0),
        vec4(parent_transform.row1.y, parent_transform.row2.y, parent_transform.row3.y, 0.0),
        vec4(parent_transform.row1.z, parent_transform.row2.z, parent_transform.row3.z, 0.0),
        vec4(0, 0, 0, 1.0)
    ))
end

local function millis_to_duration_string(duration_ms)
    local minutes = math.floor(duration_ms / 60000)
    local seconds = math.floor(duration_ms / 1000) - minutes * 60
    local milliseconds = duration_ms - seconds * 1000 - minutes * 60000

    return minutes .. ":" .. seconds .. "." .. milliseconds
end

---@param key integer
---@return zone.Ghost?
local function load_ghost_from_replay_blob(key)
    local file = do_on_ghost_file_replay_blob(READ, key)
    if file == nil then
        return nil
    end

    local buffer = {
        file = file,
        index = 1
    }
    function buffer.read(self, bytes)
        local to = self.index + bytes - 1

        if to > #self.file then
            return nil
        end

        local string = self.file:sub(self.index, to)

        self.index = self.index + bytes
        return string
    end

    local ghost = session_ghosts:restore(key, zone.parse(buffer))
    log("ghost " .. key .. " (car=" .. ghost.car_id .. ", driver= " .. ghost.driver_name .. ", laptime=" .. millis_to_duration_string(ghost.lap_time_ms) .. ") loaded from replay")

    return ghost
end

---@class CarIniConfig
---@field _configs ac.INIConfig[]
---@field iterate fun(self: CarIniConfig, prefix: string): (fun(table: table<integer, string>, index: integer?):integer, string), table<integer, string>
---@field get fun<T>(self: CarIniConfig, section: string, key: string, default_value: T?): T
---@field has_key fun(self: CarIniConfig, section: string, key: string)

---@class CarIniConfigMetaTable : CarIniConfig
local CarIniConfigMetaTable = {
    iterate = function (self, prefix)
        local unique_sections = {}

        for _, config in pairs(self._configs) do
            for _, section in config:iterate(prefix) do
                unique_sections[section] = true
            end
        end

        local sections = {}
        for section, _ in pairs(unique_sections) do
            sections[#sections + 1] = section
        end

        return pairs(sections)
    end,
    has_key = function (self, section, key)
        for _, config in pairs(self._configs) do
            local value = config:get(section, key, nil)

            if value ~= nil then
                return true
            end
        end

        return false
    end,
    get = function (self, section, key, default_value)
        for _, config in pairs(self._configs) do
            local value = config:get(section, key, nil)

            if value ~= nil then
                return config:get(section, key, default_value)
            end
        end

        return default_value
    end
}
CarIniConfigMetaTable.__index = CarIniConfigMetaTable

---@param configs ac.INIConfig[]
local function CarIniConfig(configs)
    return setmetatable({ _configs = configs }, CarIniConfigMetaTable)
end

---@class CarIniConfigs
---@field _car_folder string
---@field _ext_config ac.INIConfig
---@field _guessed ac.INIConfig
---@field _loaded ac.INIConfig
---@field lods CarIniConfig
---@field colliders CarIniConfig
---@field car CarIniConfig
---@field lights CarIniConfig
---@field _load fun(self: CarIniConfigs, name: string): CarIniConfig
---@field apply_shader_replacements fun(self: CarIniConfigs, scene: ac.SceneReference)

---@class CarIniConfigsMetaTable : CarIniConfigs
local CarIniConfigsMetaTable = {
    _load = function (self, name)
        -- Extended does not support .ini from data.acd
        local target = ac.INIConfig.parse(
            ac.INIConfig.load(self._car_folder .. "\\data\\" .. name .. ".ini", ac.INIFormat.DefaultAcd):serialize(),
            ac.INIFormat.Extended
        )

        return CarIniConfig({ self._ext_config, self._guessed, self._loaded, target })
    end,
    apply_shader_replacements = function (self, scene)
        scene
            :applyShaderReplacements(self._loaded, ac.IncludeType.Car)
            :applyShaderReplacements(self._guessed, ac.IncludeType.Car)
            :applyShaderReplacements(self._ext_config, ac.IncludeType.Car)
    end
}
function CarIniConfigsMetaTable.__index(table, key)
    if key == "apply_shader_replacements" then
        return CarIniConfigsMetaTable.apply_shader_replacements
    end

    return CarIniConfigsMetaTable._load(table, key)
end

---@param id string
---@return CarIniConfigs
local function CarIniConfigs(id)
    local car_folder = ac.getFolder(ac.FolderID.ContentCars) .. "\\" .. id

    local ext_config = ac.INIConfig.load(car_folder .. "\\extension\\ext_config.ini", ac.INIFormat.ExtendedIncludes)
    local guessed = ac.INIConfig.load(ac.getFolder(ac.FolderID.Cfg) .. "\\extension_cars_guessed\\" .. id .. ".ini", ac.INIFormat.Extended)
    local loaded = ac.INIConfig.load(ac.getFolder(ac.FolderID.ExtCfgSys) .. "\\cars\\loaded\\" .. id .. ".ini", ac.INIFormat.ExtendedIncludes)

    return setmetatable({
        _car_folder = car_folder,
        _ext_config = ext_config,
        _guessed = guessed,
        _loaded = loaded
    }, CarIniConfigsMetaTable)
end

---@class CarLightSource
---@field source ac.LightSource
---@field range number
---@field local_position vec3
---@field local_direction vec3

---@param light_sources CarLightSource[]
---@param config CarIniConfig
---@param section string
local function add_light_source_to(light_sources, config, section)
    if !config:has_key(section, "POSITION") then
        return
    end

    local function create_light_source()
        local source = ac.LightSource(ac.LightType.Regular)

        source.color = config:get(section, "COLOR", rgbm(10, 10, 10, 1)):color()
        source.specularMultiplier = config:get(section, "SPECULAR_MULT", 0)
        source.diffuseConcentration = config:get(section, "DIFFUSE_CONCENTRATION", 1)
        source.singleFrequency = config:get(section, "SINGLE_FREQUENCY", 0)
        source.rangeGradientOffset = config:get(section, "RANGE_GRADIENT_OFFSET", 0)
        source.fadeAt = config:get(section, "FADE_AT", 60)
        source.fadeSmooth = config:get(section, "FADE_SMOOTH", 20)
        source.spot = config:get(section, "SPOT", 90)
        source.spotSharpness = config:get(section, "SPOT_SHARPNESS", 0.2)
        source.volumetricLight = config:get(section, "VOLUMETRIC_LIGHT", 1) == 1
        source.skipLightMap = true
        source.affectsCars = true
        source.showInReflections = true
        source.longSpecular = config:get(section, "LONG_SPECULAR", 1)

        return source
    end

    local mirror = config:get(section, "MIRROR", 0)
    local local_position = config:get(section, "POSITION", vec3())
    -- Normalize the direction to avoid lighting issues with some configs
    local local_direction = config:get(section, "DIRECTION", vec3(0, 0, 1)):normalize()
    local range = config:get(section, "RANGE", 10)
    if mirror > 0 then
        local offset = vec3(mirror, 0, 0)

        light_sources[#light_sources + 1] = {
            local_position = local_position:add(offset, vec3()),
            local_direction = local_direction,
            range = range,
            source = create_light_source()
        }
        light_sources[#light_sources + 1] = {
            local_position = local_position:sub(offset, vec3()),
            local_direction = local_direction,
            range = range,
            source = create_light_source()
        }
    else
        light_sources[#light_sources + 1] = {
            local_position = local_position,
            local_direction = local_direction,
            range = range,
            source = create_light_source()
        }
    end
end

---@class CarEmissiveObject
---@field node ac.SceneReference
---@field on_color rgb
---@field off_color rgb

---@param objects CarEmissiveObject[]
---@param scene ac.SceneReference
---@param config CarIniConfig
---@param section string
local function add_emissive_object_to(objects, scene, config, section)
    local attribute = ""
    if config:has_key(section, "NAME") then
        attribute = "NAME"
    elseif config:has_key(section, "MESHES") then
        attribute = "MESHES"
    else
        return
    end

    for _, name in pairs(config:get(section, attribute, { "" })) do
        local node = scene:findMeshes(name)

        -- Ensure that materials are unique to avoid altering unwanted elements
        node:ensureUniqueMaterials()
        objects[#objects + 1] = {
            node = node,
            on_color = config:get(section, "COLOR", rgbm()):color(),
            off_color = config:get(section, "FALLBACK_HEADLIGHTS_COLOR", config:get(section, "OFF_COLOR", rgbm())):color()
        }
    end
end

---@class Car
---@field _node ac.SceneReference
---@field _light_sources CarLightSource[]
---@field _lights CarEmissiveObject[]
---@field _brake_lights CarEmissiveObject[]
---@field _skin string?
---@field _headlight_animation_progress number
---@field _graphics_offset vec3
---@field _front_left_disc ac.SceneReference
---@field _front_right_disc ac.SceneReference
---@field _rear_right_disc ac.SceneReference
---@field _rear_left_disc ac.SceneReference
---@field _front_left_wheel ac.SceneReference
---@field _front_right_wheel ac.SceneReference
---@field _rear_left_wheel ac.SceneReference
---@field _rear_right_wheel ac.SceneReference
---@field _front_left_suspension ac.SceneReference
---@field _front_right_suspension ac.SceneReference
---@field _rear_left_suspension ac.SceneReference
---@field _rear_right_suspension ac.SceneReference
---@field id string
---@field set_visible fun(self: Car, visible: boolean, reset_motion: boolean)
---@field update_skin fun(self: Car, id: string)
---@field update_geometry fun(self: Car, ghost_frame: zone.GhostFrame, ghost_frame_time: number, ghost_frame_index: integer, next_ghost_frame: zone.GhostFrame?)
---@field update_lights fun(self: Car, active: boolean)
---@field update_light_sources fun(self: Car, active: boolean, delta_time_ms: integer)
---@field update_brake_lights fun(self: Car, active: boolean)

---@class CarMetaTable : Car
local CarMetaTable = {
    set_visible = function (self, visible, reset_motion)
        self._node:setVisible(visible, reset_motion)

        if !visible then
            for _, light in pairs(self._light_sources) do
                light.source.range = 0
            end
        end
    end,
    update_skin = function (self, id)
        local skin = ac.getFolder(ac.FolderID.ContentCars) .. "\\" .. self.id .. "\\skins\\" .. id

    	if self._skin ~= skin then
            self._node:applySkin(skin)
            self._skin = skin
        end
    end,
    update_geometry = function (self, ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame)
        local model_center_transform = self._node:getTransformationRaw()

        local graphics_offset = self._graphics_offset:rotate(directxmath.quat_from_transform_matrix(ghost_frame.car_center_transform_matrix), vec3())
        local next_graphics_offset = nil
        if next_ghost_frame ~= nil then
            next_graphics_offset = self._graphics_offset:rotate(directxmath.quat_from_transform_matrix(next_ghost_frame.car_center_transform_matrix), vec3())
        end

        apply_transform_matrix(model_center_transform, "car_center_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, self._node:getParent():getWorldTransformationRaw(), graphics_offset, next_graphics_offset)

        apply_transform_matrix(self._front_left_wheel:getTransformationRaw(), "front_left_wheel_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, model_center_transform)
        apply_transform_matrix(self._front_right_wheel:getTransformationRaw(), "front_right_wheel_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, model_center_transform)
        apply_transform_matrix(self._rear_left_wheel:getTransformationRaw(), "rear_left_wheel_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, model_center_transform)
        apply_transform_matrix(self._rear_right_wheel:getTransformationRaw(), "rear_right_wheel_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, model_center_transform)

        local front_left_suspension_transform = self._front_left_suspension:getTransformationRaw()
        local front_right_suspension_transform = self._front_right_suspension:getTransformationRaw()
        local rear_left_suspension_transform = self._rear_left_suspension:getTransformationRaw()
        local rear_right_suspension_transform = self._rear_right_suspension:getTransformationRaw()
        apply_transform_matrix(front_left_suspension_transform, "front_left_suspension_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, model_center_transform)
        apply_transform_matrix(front_right_suspension_transform, "front_right_suspension_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, model_center_transform)
        apply_transform_matrix(rear_left_suspension_transform, "rear_left_suspension_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, model_center_transform)
        apply_transform_matrix(rear_right_suspension_transform, "rear_right_suspension_transform_matrix", ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame, model_center_transform)

        -- Update discs only if they exist
        if self._front_left_disc:getChildrenCount() ~= 0 then
            self._front_left_disc:getTransformationRaw():set(front_left_suspension_transform)
        end
        if self._front_right_disc:getChildrenCount() ~= 0 then
            self._front_right_disc:getTransformationRaw():set(front_right_suspension_transform)
        end
        if self._rear_right_disc:getChildrenCount() ~= 0 then
            self._rear_right_disc:getTransformationRaw():set(rear_right_suspension_transform)
        end
        if self._rear_left_disc:getChildrenCount() ~= 0 then
            self._rear_left_disc:getTransformationRaw():set(rear_left_suspension_transform)
        end
    end,
    update_lights = function (self, active)
        for _, light in pairs(self._lights) do
            if active then
                light.node:setMaterialProperty("ksEmissive", light.on_color)
            else
                light.node:setMaterialProperty("ksEmissive", light.off_color)
            end
        end
    end,
    update_light_sources = function (self, active, delta_time_ms)
        -- Animate headlights
        local animation_progression = delta_time_ms / 1000
        if active then
            self._headlight_animation_progress = math.min(1, self._headlight_animation_progress + animation_progression)
        else
            self._headlight_animation_progress = math.max(0, self._headlight_animation_progress - animation_progression)
        end
        self._node:setAnimation(ac.getFolder(ac.FolderID.ContentCars) .. "\\" .. self.id .. "\\animations\\lights.ksanim", self._headlight_animation_progress)

        -- Fade in or out the lights to "match" the animation
        for _, light in pairs(self._light_sources) do
            light.source.range = math.lerp(0, light.range, self._headlight_animation_progress)
        end

        -- Update position/direction of lights
        if active then
            local model_center_transform = self._node:getTransformationRaw()

            local model_rotation = directxmath.quat_from_mat4x4(model_center_transform)
            for _, light in pairs(self._light_sources) do
                light.source.position = model_center_transform:transformPointTo(vec3(), light.local_position)
                light.source.direction =  light.local_direction:rotate(model_rotation, vec3())
            end
        end
    end,
    update_brake_lights = function (self, active)
        for _, break_light in pairs(self._brake_lights) do
            if active then
                break_light.node:setMaterialProperty("ksEmissive", break_light.on_color)
            else
                break_light.node:setMaterialProperty("ksEmissive", break_light.off_color)
            end
        end
    end
}
CarMetaTable.__index = CarMetaTable

---@param id string
---@return Car
local function Car(id)
    local car_ini_configs = CarIniConfigs(id)

    local lod0_filename = car_ini_configs.lods:get("LOD_0", "FILE", "")
    local collider0_size = car_ini_configs.colliders:get("COLLIDER_0", "SIZE", vec3(6))
    local graphics_offset = car_ini_configs.car:get("BASIC", "GRAPHICS_OFFSET", vec3())

    local car = {
        _node = ac.findNodes("carsRoot:yes"):createBoundingSphereNode("ghost_" .. id, math.max(collider0_size:unpack())),
        _graphics_offset = graphics_offset,
        _headlight_animation_progress = 0,
        _skin = nil,
        id = id
    }

    local kn5 = ac.getFolder(ac.FolderID.ContentCars) .. "\\" .. id .. "\\" .. lod0_filename
    local car_model = car._node:loadKN5(kn5)
    car_model:setVirtualCarFlag(true)

    car._front_left_wheel = car._node:findNodes("WHEEL_LF")
    car._front_right_wheel = car._node:findNodes("WHEEL_RF")
    car._rear_left_wheel = car._node:findNodes("WHEEL_LR")
    car._rear_right_wheel = car._node:findNodes("WHEEL_RR")
    car._front_left_suspension = car._node:findNodes("SUSP_LF")
    car._front_right_suspension = car._node:findNodes("SUSP_RF")
    car._rear_left_suspension = car._node:findNodes("SUSP_LR")
    car._rear_right_suspension = car._node:findNodes("SUSP_RR")
    car._front_left_disc = car._node:findNodes("DISC_LF")
    car._front_right_disc = car._node:findNodes("DISC_RF")
    car._rear_right_disc = car._node:findNodes("DISC_RR")
    car._rear_left_disc = car._node:findNodes("DISC_LR")

    car._light_sources = {}
    local lights = car_ini_configs.lights
    for _, section in lights:iterate("LIGHT_HEADLIGHT") do
        add_light_source_to(car._light_sources, lights, section)
    end
    for _, section in lights:iterate("LIGHT_EXTRA") do
        add_light_source_to(car._light_sources, lights, section)
    end

    car._brake_lights = {}
    for _, section in lights:iterate("BRAKE") do
        for _, name in pairs(lights:get(section, "NAME", { "" })) do
            local node = car._node:findMeshes(name)

            -- Ensure that materials are unique to avoid altering unwanted elements
            node:ensureUniqueMaterials()
            car._brake_lights[#car._brake_lights + 1] = {
                node = node,
                on_color = lights:get(section, "COLOR", rgb()),
                off_color = lights:get(section, "OFF_COLOR", rgb())
            }
        end
    end

    for _, section in lights:iterate("EMISSIVE_BRAKE") do
        add_emissive_object_to(car._brake_lights, car._node, lights, section)
    end

    car._lights = {}
    for _, section in lights:iterate("LIGHT") do
        for _, name in pairs(lights:get(section, "NAME", { "" })) do
            local node = car._node:findMeshes(name)

            -- Ensure that materials are unique to avoid altering unwanted elements
            node:ensureUniqueMaterials()
            car._lights[#car._lights + 1] = {
                node = node,
                on_color = lights:get(section, "COLOR", rgb()),
                off_color = lights:get(section, "OFF_COLOR", rgb())
            }
        end
    end

    for _, section_prefix in pairs({ "EMISSIVE_LIGHT", "EMISSIVE_EXTRA_A", "EMISSIVE_EXTRA_B", "EMISSIVE_EXTRA_C", "EMISSIVE_EXTRA_D" }) do
        for _, section in lights:iterate(section_prefix) do
            add_emissive_object_to(car._lights, car._node, lights, section)
        end
    end

    for _, section in lights:iterate("EMISSIVE") do
        if lights:has_key(section, "FALLBACK_BRAKES_COLOR") then
            for _, name in pairs(lights:get(section, "NAME", { "" })) do

                local node = car._node:findMeshes(name)
                -- Ensure that materials are unique to avoid altering unwanted elements
                node:ensureUniqueMaterials()
                car._brake_lights[#car._brake_lights + 1] = {
                    node = node,
                    on_color = lights:get(section, "FALLBACK_BRAKES_COLOR", rgbm()):color(),
                    off_color = lights:get(section, "COLOR", rgbm()):color()
                }
            end
        else
            add_emissive_object_to(car._lights, car._node, lights, section)
        end
    end

    car_ini_configs:apply_shader_replacements(car._node)

    -- Change the parent of all the parts to move so that moving a part does not move another one because it is its child
    car._front_left_wheel:setParent(car_model)
    car._front_right_wheel:setParent(car_model)
    car._rear_left_wheel:setParent(car_model)
    car._rear_right_wheel:setParent(car_model)
    car._front_left_suspension:setParent(car_model)
    car._front_right_suspension:setParent(car_model)
    car._rear_left_suspension:setParent(car_model)
    car._rear_right_suspension:setParent(car_model)
    car._front_left_disc:setParent(car_model)
    car._front_right_disc:setParent(car_model)
    car._rear_right_disc:setParent(car_model)
    car._rear_left_disc:setParent(car_model)

    return setmetatable(car, CarMetaTable)
end

---@class NoOpCar

---@class NoOpCarMetaTable : CarMetaTable
local NoOpCarMetaTable = {
    set_visible = function (self, visible, reset_motion)
        -- Nothing to do
    end,
    update_skin = function (self, id)
        -- Nothing to do
    end,
    update_geometry = function (self, ghost_frame, ghost_frame_time, ghost_frame_index, next_ghost_frame)
        -- Nothing to do
    end,
    update_lights = function (self, active)
        -- Nothing to do
    end,
    update_light_sources = function (self, active, delta_time_ms)
        -- Nothing to do
    end,
    update_brake_lights = function (self, active)
        -- Nothing to do
    end
}
NoOpCarMetaTable.__index = NoOpCarMetaTable

local function NoOpCar(id)
    return setmetatable({ id = id }, NoOpCarMetaTable)
end

local cars = {
    ---@type table<string, Car>
    _items = {},
    ---@return fun(table: table<string, Car>, index: string?):string
    ---@return table<string, Car>
    by_id = function (self)
        return pairs(self._items)
    end,
    ---@param id string
    ---@return Car
    get = function (self, id)
        local car = self._items[id]
        if car ~= nil then
            return car
        end

        local car_folder = ac.getFolder(ac.FolderID.ContentCars) .. "\\" .. id
        if io.dirExists(car_folder) then
            car = Car(id)
            log(id .. "'s model loaded")
        else
            car = NoOpCar(id)
            log(id .. " is not installed, nothing will be displayed")
        end

        self._items[id] = car

        return car
    end
}

---@class FileSystemGhosts: Ghosts
---@field load fun(self: FileSystemGhosts, filename: string): zone.Ghost?

---@class FileSystemGhostsMetaTable : FileSystemGhosts
local FileSystemGhostsMetaTable = {
    load = function (self, filename)
        local ghost = self[filename]
        if ghost ~= nil then
            return ghost
        end

        local path = ac.getFolder(ac.FolderID.ACDocuments) .. "\\ghostcar\\" .. ac.getTrackFullID("\\") .. "\\" .. filename
        local file = io.open(path, "rb")
        if file == nil then
            log("failed to open the ghost file: " .. path)
            return nil
        end

        local parsed, ghost_or_error = pcall(zone.parse, file)
        file:close()

        if !parsed then
            log("failed to parse the ghost file: " .. path .. " (cause: " .. ghost_or_error .. ")")
            return nil
        end

        self[filename] = ghost_or_error
        return ghost_or_error
    end,
    table.unpack(GhostsMetaTable)
}
FileSystemGhostsMetaTable.__index = FileSystemGhostsMetaTable

---@type FileSystemGhosts
local file_system_ghosts = setmetatable({}, FileSystemGhostsMetaTable)

local ghost_override_filename = nil

---@return zone.Ghost?, integer
local function ghost_to_display()
    if ghost_override_filename ~= nil then
        return file_system_ghosts:load(ghost_override_filename), -1
    end

    local key = CurrentGhostStream().key
    return session_ghosts:get(key), key
end

local last_ghost_render_lap_time_ms = -1000

---@param sim ac.StateSim
---@param player_car_state ac.StateCar
local function display_ghost(sim, player_car_state)
    local ghost, key = ghost_to_display()

    if ghost == nil and sim.isReplayOnlyMode then
        ghost = load_ghost_from_replay_blob(key)
    end

    if ghost == nil then
        return
    end

    local ghost_car = cars:get(ghost.car_id)
    local lap_time_ms = player_car_state.lapTimeMs
    local ghost_frame_time = lap_time_ms / ghost.frame_time_ms
    local ghost_frame_index = math.floor(ghost_frame_time)
    local ghost_frame = ghost.frames[ghost_frame_index]
    -- Hide the ghost at the end of the lap
    if ghost_frame == nil then
        ghost_car:set_visible(false, true)
        return
    end

    -- Hide other ghosts and show the current one
    for id, car in cars:by_id() do
        car:set_visible(ghost.car_id == id, false)
    end

    if ghost.metadata ~= nil then
        ghost_car:update_skin(ghost.metadata.car_skin_id)
    end

    -- Do not update the car if the replay is paused
    local lap_time_delta_ms = math.abs(last_ghost_render_lap_time_ms - lap_time_ms)
    if lap_time_delta_ms == 0 then
        return
    end
    last_ghost_render_lap_time_ms = lap_time_ms

    ghost_car:update_geometry(ghost_frame, ghost_frame_time, ghost_frame_index, ghost.frames[ghost_frame_index + 1])

    if ghost.car_telemetry ~= nil then
        local telemetry_frame = ghost.car_telemetry.frames[math.floor(lap_time_ms / (ghost.lap_time_ms / (#ghost.car_telemetry.frames - 1)))]
        ghost_car:update_brake_lights(telemetry_frame ~= nil and telemetry_frame.brake > 0)
    end

    local active_lights = ac.getSunAngle() >= 80
    ghost_car:update_light_sources(active_lights, lap_time_delta_ms)
    ghost_car:update_lights(active_lights)
end

local extension_cars_guessed = ac.getFolder(ac.FolderID.Cfg) .. "\\extension_cars_guessed"
if !io.dirExists(extension_cars_guessed) then
    io.createDir(extension_cars_guessed .. "\\this_folder_was_created_by_gitr_to_retrieve_more_information_about_cars")
end

local current_ghost_file = nil

function script.update()
    local sim = ac.getSim()
    if sim.raceSessionType ~= ac.SessionType.Hotlap then
        return
    end

    local car_state = ac.getCarState(1)
    if car_state == nil or car_state.lapTimeMs == 0 then
        return
    end

    if sim.isReplayActive then
        display_ghost(sim, car_state)
        return
    end

    -- Hide ghosts during hotlap
    for _, car in cars:by_id() do
        car:set_visible(false, true)
    end

    local previous_ghost = current_ghost_file
    current_ghost_file = ac_ghost.getCurrentFilename()

    if previous_ghost ~= current_ghost_file then
        save_ghost(current_ghost_file)
    end
end

---@return string[]
local function list_ghost_filenames()
    local files = {}
    io.scanDir(ac.getFolder(ac.FolderID.ACDocuments) .. "\\ghostcar\\" .. ac.getTrackFullID("\\"), "*.ghost", function (file) files[#files + 1] = file end)

    return files
end

local ghost_filenames = list_ghost_filenames()
local override_ghost = refbool(false)
local selected_ghost_override_index = refnumber(-1)

function script.update_ui()
    ui.tabBar("bar", function ()
        if ac.isInReplayMode() then
            ui.tabItem("Replay", function ()
                local ghost, _ = ghost_to_display()
                if ghost ~= nil then
                    ui.beginGroup(ui.windowSize().x / 4)
                    ui.text("Displayed ghost")
                    ui.labelText(ghost.driver_name, "driver:")
                    ui.labelText(ghost.car_id, "car:")
                    if ghost.metadata ~= nil then
                        ui.labelText(ghost.metadata.car_skin_id, "skin:")
                    end

                    ui.labelText(millis_to_duration_string(ghost.lap_time_ms), "lap time:")
                    ui.endGroup()

                    ui.separator()
                end

                local cursor = ui.getCursor()
                ui.checkbox("Override ghost", override_ghost)
                ui.setCursor(vec2(cursor.x + ui.itemRectSize().x, cursor.y))

                if override_ghost.value then
                    ui.beginSubgroup()
                    ui.combo(" ", selected_ghost_override_index, ui.ComboFlags.PopupAlignLeft, ghost_filenames)
                    ui.endSubgroup()
                    ghost_override_filename = ghost_filenames[selected_ghost_override_index.value]
                else
                    ghost_override_filename = nil
                end
            end)
        end

        ui.tabItem("Logs", function ()
            ui.beginSubgroup(0)
            ui.indent(ui.availableSpaceX() - 35)
            if ui.button("Clear") then
                logs = ""
            end
            ui.endSubgroup()

            ui.separator()

            ui.childWindow("logs", vec2(), function ()
                ui.text(logs)
            end)
        end)
    end)
end
