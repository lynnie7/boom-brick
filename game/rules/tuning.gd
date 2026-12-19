class_name Tuning
extends RefCounted

const BASE_SPEED := 2.0
const SPEED_STEP := 0.3
const MAX_SPEED_BONUSES := 4
const SKATE_BONUS := 1.3

const BASE_BOMB_CAPACITY := 1
const BASE_FLAME_RANGE := 1
const BOMB_FUSE := 4.0
const FLAME_LIFETIME := 0.5
const TRAP_CREDIT_TIME := BOMB_FUSE + FLAME_LIFETIME  # how long a seal-in keeps the sealer's kill credit
const BOMB_SLIDE_SPEED := 7.0

const CONVEYOR_SPEED := 1.0
const CONVEYOR_SIDE_PUSH := 0.5  # most it pushes a player walking out sideways, as a share of their speed
const ICE_SLIDE_SPEED := 4.0
## Christmas: ice cells in all, and the number of patches they are spread over.
const ICE_CELLS := Vector2i(30, 50)
const ICE_PATCHES := Vector2i(2, 5)
## Rocks taken off the ice once the walls are up, left empty: room to slide from the start.
const ICE_THAWED_ROCKS := 4

## Most 2x2 squares free of rocks: few of them means corridors everywhere once the bricks are gone.
const MAP_MAX_OPEN_SQUARES: Dictionary[MapGen.Kind, int] = {
	MapGen.Kind.JUNGLE: 14,
	MapGen.Kind.RIVER: 24,
	MapGen.Kind.CHRISTMAS: 16,
	MapGen.Kind.PIRATE: 14,
	MapGen.Kind.ZOO: 16,
	MapGen.Kind.REEF: 24,
	MapGen.Kind.SPACE: 22,
}
const MAP_MAX_WALL := 4
const MAP_MAX_NOOK_CELLS := 6
const MAP_NOOK_LENGTH := 2
## The least and the most cells left without a brick, as a share.
const MAP_GAPS: Dictionary[MapGen.Kind, Vector2] = {
	MapGen.Kind.JUNGLE: Vector2(0.04, 0.12),
	MapGen.Kind.RIVER: Vector2(0.0, 0.08),
	MapGen.Kind.CHRISTMAS: Vector2(0.0, 0.08),
	MapGen.Kind.PIRATE: Vector2(0.0, 0.08),
	MapGen.Kind.ZOO: Vector2(0.0, 0.08),
	MapGen.Kind.REEF: Vector2(0.0, 0.08),
	MapGen.Kind.SPACE: Vector2(0.0, 0.08),
}
## How long a player with one bomb needs to break a brick and walk on.
const MAP_BRICK_SECONDS := 4.5
const MAP_MIN_CONTACT := 7.0
const MAP_ATTEMPTS := 400
const NO_TREE_CHANCE := 0.1
const TWO_TREES_CHANCE := 0.05
const TREE_MIN_STEPS := 5
const TREE_REGROW_TIME := 6.0

const CANNON_FIRST := 12.0
const CANNON_INTERVAL := 9.0
const CANNON_WARNING := 1.5

const KEEPER_FIRST := 10.0
const KEEPER_INTERVAL := 12.0
const KEEPER_WARNING := 1.5
const KEEPER_FEED_CHANCE := 0.6
const KEEPER_FEED_MIN := 2
const KEEPER_FEED_MAX := 3
const KEEPER_THROW_FLIGHT := 0.6
const KEEPER_AIM := 0.5
const KEEPER_DART_SPEED := 7.0
const KEEPER_MIN_DISTANCE := 4
const KEEPER_MAD_LINGER := 0.6
const KEEPER_FEED_LINGER := 0.4
const KEEPER_DART_MUZZLE := 0.3
const SLEEP_TIME := 2.0

const AIR_MAX := 15.0
const AIR_REFILL_TIME := 5.0
## Most seconds from a start to the first vents, bricks broken on the way: a fair first breath.
const REEF_FIRST_BREATH := 12.0
const AIR_LOW := 4.0
const AIR_LOW_REARM := 6.0
const GASP_TIME := 3.0
const GASP_SPEED_FACTOR := 0.75
const VENT_INTERVAL := 20.0
const VENT_WARNING := 3.0
const AIR_SEND_RATE := 8.0

## Space: cells per second; the push is faster, so a shoved monkey keeps ahead of it.
const SATELLITE_SPEED := 1.5
const SATELLITE_PUSH_SPEED := 3.0
const METEOR_FIRST := 15.0
const METEOR_INTERVAL := 8.0
const METEOR_WARNING := 2.0
## Steps from a monkey within which a meteor prefers to land.
const METEOR_NEAR := 3

const POWER_UP_DROP_CHANCE := 0.3
const WEIGHT_BOMB := 25
const WEIGHT_FLAME := 26
const WEIGHT_BOOTS := 16
const WEIGHT_GLOVE := 8
const WEIGHT_SKATE := 5
const WEIGHT_BLOWGUN := 6
const WEIGHT_MINE := 6
const WEIGHT_HAMMER := 6
const WEIGHT_PINEAPPLE := 6

const BLOWGUN_USES := 1
const MINE_USES := 1
const HAMMER_USES := 2
const PINEAPPLE_USES := 1
const BLOW_TIME := 0.25
const DART_SPEED := 12.0
const CONFUSE_TIME := 3.0
const DART_MAX_CATCH_UP := 0.3
const DART_KNOCK_CELLS := 2
const CONFUSED_SPEED := 0.5
const HAMMER_WINDUP := 0.6
const THROW_TIME := 0.25
const PINEAPPLE_DISTANCE := 3
const PINEAPPLE_FLIGHT := 0.45

const PLAYER_RADIUS := 0.4
const TURN_BUFFER := 0.2

const ROUND_TIME := 90.0
const FAST_ROUND_TIME := 20.0
const TIMER_ALERT := 10.0
const CLOSE_INTERVAL := 0.3
const CLOSE_SLOW_INTERVAL := 0.6
const CLOSE_SLOW_AFTER := 45
const CLOSE_WARNING := 0.75
const FINAL_AREA := 3
const FINAL_AREA_MIN_OPEN := 5
const FINAL_AREA_TIME := 15.0
const SHOWDOWN_DELAY := 0.7
const SHOWDOWN_SPEED := 3.0
const SHOWDOWN_RAMP := 4.0

const DEFAULT_TARGET_SCORE := 3
## Must contain DEFAULT_TARGET_SCORE.
const TARGET_SCORE_OPTIONS: Array[int] = [1, 3, 5, 7]
const COUNTDOWN_TIME := 3.0
const END_DELAY := 2.0
const END_CHEER_AFTER_BANNER := 0.5
const BANNER_TIME := 1.6
const SCOREBOARD_TIME := 3.0
const FAST_ROUNDS_PACE := 0.3
## BotBrain.Level.EASY: an away seat is not a free kill, and going away never helps.
const AUTOPILOT_LEVEL := 0
const MAX_BOMB_DISTANCE := 1
const MINE_ARM_GRACE := 0.3
const PUSH_REQUEST_INTERVAL := 0.25
