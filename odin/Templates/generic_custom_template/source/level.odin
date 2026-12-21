package game

import "base:runtime"
import hm "core:container/handle_map"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import rl "vendor:raylib"

// Binary file format constants
COLLISION_CHUNK_VERSION :: 1
VISUAL_CHUNK_VERSION :: 1

//Uses json for development and binary on release
USE_BINARY_FORMAT :: #config(RELEASE, false) // Binary in release, JSON in debug
CHUNK_SIZE :: 32
TILE_SIZE :: 16
TOTAL_CHUNK_PIXELS :: CHUNK_SIZE * TILE_SIZE
CHUNKS_ABOVE :: 2
CHUNKS_BELOW :: 3
VISUAL_UNLOAD_DISTANCE_IN_CHUNKS :: 2

Level :: struct {
	//always loaded
	collision_map:         map[ChunkCoord]Collision_Chunk,
	//dynamically loaded visual content
	active_chunks:         map[ChunkCoord]Visual_Chunk,
	//level metadata
	world_bounds:          struct {
		min_chunk, max_chunk: ChunkCoord,
	},
	//player tracking
	player_chunk:          ChunkCoord,
	player_pos:            Vec2,
	//performance tracking
	last_chunk_update:     f64,
	chunk_update_interval: f64,
}

level: Level

ChunkCoord :: struct {
	x, y: i32,
}

Decoration :: struct {
	pos:    Vec2,
	sprite: Sprite_ID,
	layer:  i32,
}

Tile_Type :: enum u8 {
	EMPTY    = 0,
	SOLID    = 1,
	PLATFORM = 2,
	SPIKE    = 3,
	LADDER   = 4,
}

Sprite_ID :: enum u32 {
	NONE         = 0,
	GRASS_TILE   = 1,
	STONE_TILE   = 2,
	SPIKE_SPRITE = 3,
}

// Chunk structures
Collision_Chunk :: struct {
	tiles:    [CHUNK_SIZE][CHUNK_SIZE]Tile_Type,
	has_data: bool,
}

Visual_Chunk :: struct {
	coord_x:          i32,
	coord_y:          i32,
	sprites:          [CHUNK_SIZE][CHUNK_SIZE]Sprite_ID,
	entities:         [dynamic]Entity_Handle,
	decorations:      [dynamic]Decoration,
	last_access_time: f64,
	is_dirty:         bool, // Needs to be saved
}

// JSON structures for serialization
JSON_Collision_Chunk :: struct {
	chunk_x: i32,
	chunk_y: i32,
	tiles:   [CHUNK_SIZE][CHUNK_SIZE]u8, // Store as numbers for JSON
}

// chunk_pos is the x and y position of the entity within the chunk, in tile coordinates (0-31)
// kind is the type of entity, which can be used to determine its behavior and appearance
JSON_Entity :: struct {
	chunk_pos: [2]f32,
	kind:      EntityKind,
}

JSON_Decoration :: struct {
	pos:    [2]f32,
	sprite: u32,
	layer:  i32,
}

JSON_Visual_Chunk :: struct {
	coord_x:     i32,
	coord_y:     i32,
	sprites:     [CHUNK_SIZE][CHUNK_SIZE]u32,
	entities:    []JSON_Entity,
	decorations: []JSON_Decoration,
}

//initializes levels
init_level :: proc(level: ^Level) {
	fmt.printf("Init_level\n")

	current_level := g.level_num
	level.collision_map = make(map[ChunkCoord]Collision_Chunk)
	level.active_chunks = make(map[ChunkCoord]Visual_Chunk)
	level.chunk_update_interval = 0.1 // Update chunks 10 times per second

	// Set world bounds (example: 1 chunk wide, 20 chunks tall)
	level.world_bounds.min_chunk = {0, 0}
	level.world_bounds.max_chunk = {0, 7}

	for y := 0; y <= int(level.world_bounds.max_chunk.y); y += 1 {
		level.collision_map[ChunkCoord{0, i32(y)}] = load_collision_chunk({0, i32(y)})
	}

	//start player at ground level 0,0
	level.player_chunk = ChunkCoord{0, 0}
	level.player_pos = tile_pos_to_world_pos({f32(1), f32(1)})
	fmt.printf("Initial player world position: %v\n", level.player_pos)
	get_player().pos = level.player_pos
	for i := 0; i < int(level.player_chunk.y) + CHUNKS_ABOVE; i += 1 {
		c := ChunkCoord{0, i32(i)}
		level.active_chunks[c] = load_visual_chunk(&g.level, c, rl.GetTime())
		//load_visual_chunk(&g.level, c, rl.GetTime())
	}
}

//Fade draws the level with a fade
draw_level :: proc(fade: f32) {
	//fmt.printf("Level.active_chunks size: %i\n", len(level.active_chunks))
	for coord in level.active_chunks {
		chunk := level.active_chunks[coord]
		draw_visual_chunk(coord, chunk, game_camera())
	}
	//draw_entities(fade)
}

load_collision_chunk :: proc(coord: ChunkCoord) -> Collision_Chunk {
	when USE_BINARY_FORMAT {
		fmt.printf("Loading collision chunk BINARY %v\n", coord)
		return load_collision_chunk_from_binary(coord)

	} else {
		fmt.printf("Loading collision chunk JSON %v\n", coord)
		return load_collision_chunk_from_json(coord)
	}
}

// Visual chunk management
load_visual_chunk :: proc(level: ^Level, coord: ChunkCoord, current_time: f64) -> Visual_Chunk {
	when USE_BINARY_FORMAT {
		fmt.printf("Loading visual chunk BINARY %v\n", coord)
		return load_visual_chunk_from_binary(coord)

	} else {
		fmt.printf("Loading visual chunk JSON %v\n", coord)
		return load_visual_chunk_from_json(coord)
	}

	/*
	if coord in level.active_chunks {
		// Update access time
		chunk := &level.active_chunks[coord]
		chunk.last_access_time = current_time
		fmt.printf("Visual chunk (%d, %d) already loaded\n", coord.x, coord.y)
		return
	}
	// Check bounds
	if coord.x < level.world_bounds.min_chunk.x ||
	   coord.x > level.world_bounds.max_chunk.x ||
	   coord.y < level.world_bounds.min_chunk.y ||
	   coord.y > level.world_bounds.max_chunk.y {
		// Out of bounds
		fmt.printf("Visual chunk (%d, %d) out of bounds, not loading\n", coord.x, coord.y)
		return
	}

	fmt.printf("Trying to load visual chunk (%d, %d)\n", coord.x, coord.y)
	// Load visual data
	visual_chunk := load_visual_chunk_binary(coord)
	visual_chunk.last_access_time = current_time
	level.active_chunks[coord] = visual_chunk
	fmt.printf("Loaded visual chunk (%d, %d)\n", coord.x, coord.y)*/
}

world_pos_to_chunk :: proc(world_pos: [2]f32) -> ChunkCoord {
	chunk_size_world := f32(CHUNK_SIZE * TILE_SIZE)
	return {
		i32(math.floor(world_pos.x / chunk_size_world)),
		i32(math.floor(world_pos.y / chunk_size_world)), // Y increases downward
	}
}

chunk_to_world_pos :: proc(chunk: ChunkCoord) -> [2]f32 {
	chunk_size_world := f32(CHUNK_SIZE * TILE_SIZE)
	return {
		f32(chunk.x) * chunk_size_world,
		f32(chunk.y) * -chunk_size_world, // Keep Y increasing downward
	}
}

get_tile_in_world :: proc(level: ^Level, world_pos: [2]f32) -> Tile_Type {
	chunk_coord := world_pos_to_chunk(world_pos)
	// Check if collision chunk exists
	collision_chunk, chunk_exists := &level.collision_map[chunk_coord]
	if !chunk_exists || !collision_chunk.has_data {
		return .EMPTY
	}
	// Convert to local tile coordinates within chunk
	chunk_world_pos := chunk_to_world_pos(chunk_coord)
	local_pos := world_pos - chunk_world_pos
	tile_x := i32(local_pos.x / TILE_SIZE)
	tile_y := i32(local_pos.y / TILE_SIZE)
	// Bounds check
	if tile_x < 0 || tile_x >= CHUNK_SIZE || tile_y < 0 || tile_y >= CHUNK_SIZE {
		return .EMPTY
	}
	return collision_chunk.tiles[tile_y][tile_x]
}

// Collision chunk management
ensure_collision_chunk_loaded :: proc(level: ^Level, coord: ChunkCoord) {
	if coord in level.collision_map {return}
	// Check bounds
	if coord.x < level.world_bounds.min_chunk.x ||
	   coord.x > level.world_bounds.max_chunk.x ||
	   coord.y < level.world_bounds.min_chunk.y ||
	   coord.y > level.world_bounds.max_chunk.y {
		return
	}
	chunk := load_collision_chunk_binary(coord)
	level.collision_map[coord] = chunk
	fmt.printf("Loaded collision chunk (%d, %d)\n", coord.x, coord.y)
}


unload_distant_visual_chunks :: proc(level: ^Level, player_chunk: ChunkCoord, current_time: f64) {
	chunks_to_remove := make([dynamic]ChunkCoord, context.temp_allocator)
	for coord, chunk in level.active_chunks {
		// Calculate Manhattan distance
		distance := abs(coord.x - player_chunk.x) + abs(coord.y - player_chunk.y)
		if distance > VISUAL_UNLOAD_DISTANCE_IN_CHUNKS {
			// Save chunk if dirty before unloading
			if chunk.is_dirty {
				save_visual_chunk_to_disk(coord, chunk)
			}
			append(&chunks_to_remove, coord)
		}
	}
	// Remove distant chunks
	for coord in chunks_to_remove {
		delete_key(&level.active_chunks, coord)
		fmt.printf("Unloaded visual chunk (%d, %d)\n", coord.x, coord.y)
	}
}

// Main chunk management update
update_chunks :: proc(level: ^Level) {
	//level := &game_memory.level
	current_time := g.current_time
	// Skip update if not enough time has passed
	if current_time - level.last_chunk_update < level.chunk_update_interval {return}
	level.last_chunk_update = current_time
	// Update player chunk
	level.player_chunk = world_pos_to_chunk(level.player_pos)
	// Ensure collision chunks are loaded in a radius around player
	for dy in -CHUNKS_BELOW ..< CHUNKS_ABOVE {
		for dx in -1 ..< 1 { 	// Assuming narrow vertical levels
			chunk_coord := ChunkCoord {
				level.player_chunk.x + i32(dx),
				level.player_chunk.y + i32(dy),
			}
			ensure_collision_chunk_loaded(level, chunk_coord)
		}
	}
	// Load visual chunks near player
	for dy in -2 ..< 2 {
		for dx in -1 ..< 1 {
			chunk_coord := ChunkCoord {
				level.player_chunk.x + i32(dx),
				level.player_chunk.y + i32(dy),
			}
			load_visual_chunk(level, chunk_coord, current_time)
		}
	}
	player := get_player()
	player_velocity_y := player.vel.y
	if player_velocity_y > 500.0 {
		predicted_chunks := i32(abs(player_velocity_y) / f32(CHUNK_SIZE * TILE_SIZE))
		for i in i32(1) ..< predicted_chunks {
			chunk_coord := ChunkCoord{level.player_chunk.x, level.player_chunk.y - i}
			ensure_collision_chunk_loaded(level, chunk_coord)
			load_visual_chunk(level, chunk_coord, current_time)
		}
	}
	unload_distant_visual_chunks(level, level.player_chunk, current_time)
}

// File paths
get_collision_chunk_path :: proc(coord: ChunkCoord) -> string {
	return fmt.aprintf("data/chunks/binary/collision/chunk_%d_%d.dat", coord.x, coord.y)
}

get_visual_chunk_path :: proc(coord: ChunkCoord) -> string {
	return fmt.aprintf("data/chunks/binary/visual/chunk_%d_%d.dat", coord.x, coord.y)
}

// Binary collision chunk format:
// [4 bytes: chunk_x] [4 bytes: chunk_y] [1024 bytes: tile data]
load_collision_chunk_binary :: proc(coord: ChunkCoord) -> Collision_Chunk {
	chunk := Collision_Chunk {
		has_data = false,
	}
	filepath := get_collision_chunk_path(coord)
	defer delete(filepath)

	data, err := os.read_entire_file_from_path(filepath, context.allocator)
	if err != nil {
		fmt.printf("Could not read collision chunk file: %s\n", filepath)
		return generate_default_collision_chunk(coord)
	}
	defer delete(data)

	//start reading data
	offset := 0
	chunk_x := (cast(^i32)&data[offset])^; offset += 4
	chunk_y := (cast(^i32)&data[offset])^; offset += 4
	// Verify chunk coordinates match
	if chunk_x != coord.x || chunk_y != coord.y {
		fmt.printf("Chunk coordinate mismatch in file: %s\n", filepath)
		return chunk
		//return generate_default_collision_chunk(coord)
	}

	// Copy tile data directly
	tile_data_start := 8
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			idx := tile_data_start + y * CHUNK_SIZE + x
			chunk.tiles[y][x] = cast(Tile_Type)data[idx]
		}
	}

	chunk.has_data = true
	fmt.printf("Loaded collision chunk (%d, %d) from binary file\n", coord.x, coord.y)
	return chunk
}

// JSON file paths
get_collision_chunk_json_path :: proc(coord: ChunkCoord) -> string {
	return fmt.aprintf("data/chunks/json/collision/chunk_%d_%d.json", coord.x, coord.y)
}

get_visual_chunk_json_path :: proc(coord: ChunkCoord) -> string {
	return fmt.aprintf("data/chunks/json/visual/chunk_%d_%d.json", coord.x, coord.y)
}

// JSON loading functions (use these instead of binary if you prefer JSON)
load_collision_chunk_from_json :: proc(coord: ChunkCoord) -> Collision_Chunk {
	f_name := "load_collision_chunk_from_json::(coord:ChunkCoord)->Collision_Chunk : "
	chunk := Collision_Chunk {
		has_data = false,
	}

	filepath := get_collision_chunk_json_path(coord)
	defer delete(filepath)

	data, read_ok := os.read_entire_file_from_path(filepath, context.allocator)
	if read_ok != nil {
		fmt.printf("%s Could not read collision chunk JSON: %s\n", f_name, filepath)
		return generate_default_collision_chunk(coord)
	}
	defer delete(data)
	defer free_all(context.temp_allocator)
	// Parse JSON
	json_chunk: JSON_Collision_Chunk
	parse_error := json.unmarshal(data, &json_chunk, allocator = context.temp_allocator)
	if parse_error != nil {
		fmt.printf("Failed to parse collision chunk JSON: %s, error: %v\n", filepath, parse_error)
		return generate_default_collision_chunk(coord)
	}

	// Verify coordinates
	if json_chunk.chunk_x != coord.x || json_chunk.chunk_y != coord.y {
		fmt.printf("Collision chunk coordinate mismatch in JSON: %s\n", filepath)
		return generate_default_collision_chunk(coord)
	}

	// Convert data
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			chunk.tiles[y][x] = cast(Tile_Type)json_chunk.tiles[y][x]
		}
	}

	chunk.has_data = true
	fmt.printf("Loaded collision chunk (%d, %d) from JSON\n", coord.x, coord.y)
	//fmt.printf("Chunk data: %v\n", chunk)

	return chunk
}

load_visual_chunk_from_json :: proc(coord: ChunkCoord) -> Visual_Chunk {
	chunk := Visual_Chunk {
		entities    = make([dynamic]Entity_Handle),
		decorations = make([dynamic]Decoration),
		is_dirty    = false,
	}

	filepath := get_visual_chunk_json_path(coord)
	defer delete(filepath)

	data, err := os.read_entire_file_from_path(filepath, context.allocator)
	if err != nil {
		fmt.printf("Could not read visual chunk JSON: %s\n%s", filepath, err)
		//return generate_default_visual_chunk(coord)
	}
	defer delete(data)

	defer free_all(context.temp_allocator)
	// Parse JSON
	json_chunk: JSON_Visual_Chunk
	parse_error := json.unmarshal(data, &json_chunk, allocator = context.temp_allocator)
	if parse_error != nil {
		fmt.printf("Failed to parse visual chunk JSON: %s, error: %v\n", filepath, parse_error)
		return generate_default_visual_chunk(coord)
	}
	fmt.printf("Successfully parsed json_visual_chunk: %v\n", filepath)

	// Verify coordinates
	if json_chunk.coord_x != coord.x || json_chunk.coord_y != coord.y {
		fmt.printf("Visual chunk coordinate mismatch in JSON: %s\n", filepath)
		return generate_default_visual_chunk(coord)
	}

	chunk.coord_x = json_chunk.coord_x
	chunk.coord_y = json_chunk.coord_y

	// Convert sprite data
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			chunk.sprites[y][x] = cast(Sprite_ID)json_chunk.sprites[y][x]
		}
	}

	// Convert entities
	for json_entity in json_chunk.entities {
		//create entity_handle
		{
			fmt.printf(
				"Creating entity from JSON: kind=%v, pos=%v\n",
				json_entity.kind,
				json_entity.chunk_pos,
			)
			//create_bullfrog(json_entity.chunk_pos, json_entity.kind)
			//entity := create_entity(json_entity.chunk_pos, json_entity.kind)
			//append(&chunk.entities, entity)
			entity := hm.add(
				&g.entities,
				Entity{pos = json_entity.chunk_pos, kind = json_entity.kind},
			)
			append(&chunk.entities, entity)
		}
	}

	// Convert decorations
	for json_decoration in json_chunk.decorations {
		decoration := Decoration {
			pos    = json_decoration.pos,
			sprite = cast(Sprite_ID)json_decoration.sprite,
			layer  = json_decoration.layer,
		}
		append(&chunk.decorations, decoration)
	}

	fmt.printf("Loaded visual chunk (%d, %d) from JSON\n", coord.x, coord.y)
	return chunk
}

save_collision_chunk_to_json :: proc(coord: ChunkCoord, chunk: Collision_Chunk) {
	filepath := get_collision_chunk_json_path(coord)
	defer delete(filepath)

	// Create directory if it doesn't exist
	os.make_directory("data/chunks/collision")

	// Convert to JSON structure
	json_chunk := JSON_Collision_Chunk {
		//version = COLLISION_CHUNK_VERSION,
		chunk_x = coord.x,
		chunk_y = coord.y,
	}

	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			json_chunk.tiles[y][x] = cast(u8)chunk.tiles[y][x]
		}
	}

	// Marshal to JSON
	json_data, marshal_error := json.marshal(json_chunk, {pretty = true})
	if marshal_error != nil {
		fmt.printf("Failed to marshal collision chunk to JSON: %v\n", marshal_error)
		return
	}
	defer delete(json_data)

	// Write to file
	write_ok := os.write_entire_file(filepath, json_data)
	if write_ok != nil {
		fmt.printf("Failed to save collision chunk JSON: %s\n", filepath)
	} else {
		fmt.printf("Saved collision chunk (%d, %d) to JSON\n", coord.x, coord.y)
	}
}

save_visual_chunk_to_json :: proc(coord: ChunkCoord, chunk: Visual_Chunk) {
	filepath := get_visual_chunk_json_path(coord)
	defer delete(filepath)

	// Create directory if it doesn't exist
	os.make_directory("data/chunks/visual")

	// Convert to JSON structure
	json_chunk := JSON_Visual_Chunk {
		coord_x     = coord.x,
		coord_y     = coord.y,
		entities    = make([]JSON_Entity, len(chunk.entities)),
		decorations = make([]JSON_Decoration, len(chunk.decorations)),
	}
	defer delete(json_chunk.entities)
	defer delete(json_chunk.decorations)

	// Convert sprite data
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			json_chunk.sprites[y][x] = cast(u32)chunk.sprites[y][x]
		}
	}

	// Convert entities
	for entity, i in chunk.entities {
		e := hm.dynamic_get(&g.entities, entity)
		json_chunk.entities[i] = JSON_Entity {
			chunk_pos = e.pos,
			kind      = e.kind,
		}
	}

	// Convert decorations
	for decoration, i in chunk.decorations {
		json_chunk.decorations[i] = JSON_Decoration {
			pos    = decoration.pos,
			sprite = cast(u32)decoration.sprite,
			layer  = decoration.layer,
		}
	}

	// Marshal to JSON
	json_data, marshal_error := json.marshal(json_chunk, {pretty = true})
	if marshal_error != nil {
		fmt.printf("Failed to marshal visual chunk to JSON: %v\n", marshal_error)
		return
	}
	defer delete(json_data)

	// Write to file
	write_ok := os.write_entire_file(filepath, json_data)
	if write_ok != nil {
		fmt.printf("Failed to save visual chunk JSON: %s\n", filepath)
	} else {
		fmt.printf("Saved visual chunk (%d, %d) to JSON\n", coord.x, coord.y)
	}
}

// CONFIGURATION: Choose your approach
// ==================================
// To use JSON instead of binary, replace the function calls:
// load_collision_chunk_binary -> load_collision_chunk_from_json
// load_visual_chunk_binary -> load_visual_chunk_from_json
// save_collision_chunk_binary -> save_collision_chunk_to_json
// save_visual_chunk_to_disk -> save_visual_chunk_to_json

// Binary visual chunk format:
// [4 bytes: chunk_x] [4 bytes: chunk_y]
// [4096 bytes: sprite data] [4 bytes: entity_count] [entity_data...]
// [4 bytes: decoration_count] [decoration_data...]
load_visual_chunk_binary :: proc(coord: ChunkCoord) -> Visual_Chunk {
	f_name := "load_visual_chunk_binary::(coord:ChunkCoord)->Visual_Chunk : "
	chunk := Visual_Chunk {
		entities    = make([dynamic]Entity_Handle),
		decorations = make([dynamic]Decoration),
		is_dirty    = false,
	}
	filepath := get_visual_chunk_path(coord)
	defer delete(filepath)
	data, read_ok := os.read_entire_file_from_path(filepath, context.allocator)
	if read_ok != nil {
		fmt.printf("Could not read visual chunk file: %s\n", filepath)
		return generate_default_visual_chunk(coord)
	}
	defer delete(data)
	if len(data) < 12 + CHUNK_SIZE * CHUNK_SIZE * 4 {
		fmt.printf("Invalid visual chunk file size: %s\n", filepath)
		return generate_default_visual_chunk(coord)
	}

	offset := 0
	// Read header
	chunk_x := (cast(^i32)&data[offset])^; offset += 4
	chunk_y := (cast(^i32)&data[offset])^; offset += 4
	// Verify coordinates
	if chunk_x != coord.x || chunk_y != coord.y {
		fmt.printf("%s Visual chunk coordinate mismatch in file: %s\n", f_name, filepath)
		return generate_default_visual_chunk(coord)
	}
	// Read sprite data
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			chunk.sprites[y][x] = cast(Sprite_ID)(cast(^u32)&data[offset])^
			offset += 4
			fmt.printf("Sprite at (%d, %d): %d\n", x, y, chunk.sprites[y][x])
		}
	}
	// Read entities
	entity_count := (cast(^i32)&data[offset])^; offset += 4
	fmt.printf("Entity count: %i\n", entity_count)
	for i := 0; i < int(entity_count); i += 1 {
		kind := (cast(^EntityKind)&data[offset])^; offset += 4
		pos_x := (cast(^f32)&data[offset])^; offset += 4
		pos_y := (cast(^f32)&data[offset])^; offset += 4
		handle := create_entity(kind, {pos_x, pos_y})
		append(&chunk.entities, handle)
	}
	// Read decorations
	decoration_count := (cast(^i32)&data[offset])^; offset += 4
	fmt.printf("%s Decoration count: %i\n", f_name, decoration_count)
	for i := 0; i < int(decoration_count); i += 1 {
		decoration := Decoration{}
		decoration.pos.x = (cast(^f32)&data[offset])^; offset += 4
		decoration.pos.y = (cast(^f32)&data[offset])^; offset += 4
		//decoration.sprite = cast(Texture_Name)(cast(^u32)&data[offset])^;offset += 4
		decoration.layer = (cast(^i32)&data[offset])^; offset += 4
		append(&chunk.decorations, decoration)
	}

	fmt.printf("Loaded visual chunk (%d, %d) from binary file\n", coord.x, coord.y)
	return chunk
}

save_collision_chunk_binary :: proc(coord: ChunkCoord, chunk: Collision_Chunk) {
	fmt.printf("TODO - FIX COLLISION CHUNK SAVE TO DISK\n")
	//return

	filepath := get_collision_chunk_path(coord)
	defer delete(filepath)
	// Create directory if it doesn't exist
	os.make_directory("data/chunks/collision")
	// Calculate file size
	file_size := 12 + CHUNK_SIZE * CHUNK_SIZE
	data := make([]u8, file_size)
	defer delete(data)
	offset := 0
	(cast(^i32)&data[offset])^ = coord.x; offset += 4
	(cast(^i32)&data[offset])^ = coord.y; offset += 4
	// Write tile data
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			data[offset] = cast(u8)chunk.tiles[y][x]
			offset += 1
		}
	}
	// Write to file
	write_ok := os.write_entire_file(filepath, data)
	if write_ok != nil {
		fmt.printf("Failed to save collision chunk: %s\n", filepath)
	} else {
		fmt.printf("Saved collision chunk (%d, %d) to binary file\n", coord.x, coord.y)
	}
}

save_visual_chunk_to_disk :: proc(coord: ChunkCoord, chunk: Visual_Chunk) {
	filepath := get_visual_chunk_path(coord)
	defer delete(filepath)
	// Create directory if it doesn't exist
	os.make_directory("data/chunks/visual")
	// Calculate file size
	base_size := 8 + CHUNK_SIZE * CHUNK_SIZE * 4 + 8 // header + sprites + counts
	entity_size := len(chunk.entities) * (4 * 4 + 4) // 4 floats + 1 u32 per entity
	decoration_size := len(chunk.decorations) * (2 * 4 + 4 + 4) // 2 floats + 2 i32s per decoration
	file_size := base_size + entity_size + decoration_size
	data := make([]u8, file_size)
	defer delete(data)
	offset := 0
	// Write header
	(cast(^i32)&data[offset])^ = VISUAL_CHUNK_VERSION; offset += 4
	(cast(^i32)&data[offset])^ = coord.x; offset += 4
	(cast(^i32)&data[offset])^ = coord.y; offset += 4

	// Write sprite data
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			(cast(^u32)&data[offset])^ = cast(u32)chunk.sprites[y][x]
			offset += 4
		}
	}

	// Write entities
	(cast(^i32)&data[offset])^ = i32(len(chunk.entities)); offset += 4
	for handle in chunk.entities {
		e := hm.dynamic_get(&g.entities, handle)
		(cast(^f32)&data[offset])^ = e.pos.x; offset += 4
		(cast(^f32)&data[offset])^ = e.pos.y; offset += 4
		(cast(^f32)&data[offset])^ = e.vel.x; offset += 4
		(cast(^f32)&data[offset])^ = e.vel.y; offset += 4
		//(cast(^u32)&data[offset])^ = cast(u32)entity.sprite;offset += 4
	}
	// Write decorations
	(cast(^i32)&data[offset])^ = i32(len(chunk.decorations)); offset += 4
	for decoration in chunk.decorations {
		(cast(^f32)&data[offset])^ = decoration.pos.x; offset += 4
		(cast(^f32)&data[offset])^ = decoration.pos.y; offset += 4
		//(cast(^u32)&data[offset])^ = cast(u32)decoration.sprite;offset += 4
		(cast(^i32)&data[offset])^ = decoration.layer; offset += 4
	}
	// Write to file
	write_ok := os.write_entire_file(filepath, data)
	if write_ok != nil {
		fmt.printf("Failed to save visual chunk: %s\n", filepath)
	} else {
		fmt.printf("Saved visual chunk (%d, %d) to binary file\n", coord.x, coord.y)
	}
}

// Fallback generation for missing chunks
generate_default_collision_chunk :: proc(coord: ChunkCoord) -> Collision_Chunk {
	fmt.printf("Generating default collision chunk at %v\n", coord)
	chunk := Collision_Chunk {
		has_data = true,
	}
	// Generate some basic terrain
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			if y == CHUNK_SIZE - 1 { 	// Bottom row is solid
				chunk.tiles[y][x] = .SOLID
			} else if coord.y == 0 && y > CHUNK_SIZE - 5 { 	// Some platforms in bottom chunk
				if x % 8 == 0 {
					chunk.tiles[y][x] = .PLATFORM
				}
			} else {
				chunk.tiles[y][x] = .EMPTY
			}
		}
	}
	fmt.printf("Generated default collision chunk has data? %v\n", chunk.has_data)
	return chunk
}

generate_default_visual_chunk :: proc(coord: ChunkCoord) -> Visual_Chunk {
	chunk := Visual_Chunk {
		entities    = make([dynamic]Entity_Handle),
		decorations = make([dynamic]Decoration),
		is_dirty    = false,
	}
	// Generate matching visual sprites
	for y in 0 ..< CHUNK_SIZE {
		for x in 0 ..< CHUNK_SIZE {
			if y == CHUNK_SIZE - 1 {
				chunk.sprites[y][x] = .STONE_TILE
			} else if coord.y == 0 && y > CHUNK_SIZE - 5 && x % 8 == 0 {
				chunk.sprites[y][x] = .GRASS_TILE
			} else {
				chunk.sprites[y][x] = .NONE
			}
		}
	}
	return chunk
}

//update the level entities
update_level :: proc(level: ^Level, dt: f32) {
	// Update entities in active chunks
	//update_player(dt)
	update_chunks(level)
	for coord in level.active_chunks {
		chunk := &level.active_chunks[coord]
		for entity_handle in chunk.entities {
			// Skip player
			if (entity_handle.idx != 1) {
				update_entity_generic(entity_handle, dt)
				continue
			}
		}
	}
}

// Cleanup
cleanup_level :: proc(level: ^Level) {
	//Save any
	for coord, chunk in level.active_chunks {
		if chunk.is_dirty {
			save_visual_chunk_to_disk(coord, chunk)
		}
		delete(chunk.entities)
		delete(chunk.decorations)
	}
	delete(level.collision_map)
	delete(level.active_chunks)
}
