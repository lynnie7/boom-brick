class_name MatchRecord
extends RefCounted

enum Cause { BOMB, MINE, PINEAPPLE, HAMMER, CANNON, WALL, DROWN, TRAP, METEOR }
enum Medal { GOLD_EXCEPTIONAL, SILVER_FEAT, BRONZE_FUNNY }

const MAX_AWARDS := 4
const MAX_AWARDS_PER_PLAYER := 2
## Count awards with "per_round" never ask for less than this many rounds' worth.
const MIN_SCALED_ROUNDS := 3
## The leader needs at least this times the runner-up's value.
const LEAD_RATIO := 1.1
const AWARDS: Array[Dictionary] = [
	{"id": "flawless", "title": "Flawless", "text": "Won every round", "medal": Medal.GOLD_EXCEPTIONAL, "min": 1},
	{"id": "remontada", "title": "Remontada", "text": "Won from last place", "medal": Medal.GOLD_EXCEPTIONAL, "min": 1},
	{"id": "multi_kill", "title": "Multi-kill", "text": "Killed 2+ in one blast", "plural": "%d blasts with 2+ kills", "medal": Medal.GOLD_EXCEPTIONAL, "min": 1, "per_round": 0.15},
	{"id": "hammer", "title": "Hammer time", "text": "%d hammer kill", "plural": "%d hammer kills", "medal": Medal.GOLD_EXCEPTIONAL, "min": 1, "per_round": 0.1},
	{"id": "kingslayer", "title": "Kingslayer", "text": "Killed the leader %d times", "medal": Medal.SILVER_FEAT, "min": 2, "per_round": 0.22},
	{"id": "revenge", "title": "Sweet revenge", "text": "Killed their killer %d times", "medal": Medal.SILVER_FEAT, "min": 2, "per_round": 0.3},
	{"id": "nemesis", "title": "Nemesis", "text": "Killed {victim} %d times", "medal": Medal.SILVER_FEAT, "min": 3, "per_round": 0.45},
	{"id": "last_second", "title": "Last second", "text": "Won as the walls closed", "plural": "Won as the walls closed %d times", "medal": Medal.SILVER_FEAT, "min": 1, "per_round": 0.2},
	{"id": "hunter", "title": "Hunter", "text": "%d kills", "medal": Medal.SILVER_FEAT, "min": 1, "per_round": 1.1},
	{"id": "kamikaze", "title": "Kamikaze", "text": "Took a victim down %d times", "medal": Medal.BRONZE_FUNNY, "min": 2, "per_round": 0.3},
	{"id": "oops", "title": "Forgot to run", "text": "Blew themselves up %d times", "medal": Medal.BRONZE_FUNNY, "min": 2, "per_round": 0.45},
	{"id": "pacifist", "title": "Pacifist", "text": "Won %d rounds, no kill", "medal": Medal.SILVER_FEAT, "min": 2},
	{"id": "mines", "title": "Minefield", "text": "%d mine kills", "medal": Medal.SILVER_FEAT, "min": 2, "per_round": 0.3},
	{"id": "trapper", "title": "Trapper", "text": "%d trap kill", "plural": "%d trap kills", "medal": Medal.SILVER_FEAT, "min": 2, "per_round": 0.25},
	{"id": "pineapples", "title": "Fruit salad", "text": "%d pineapple kill", "plural": "%d pineapple kills", "medal": Medal.SILVER_FEAT, "min": 1, "per_round": 0.2},
	{"id": "crushed", "title": "Crushed", "text": "Squashed by a wall %d times", "medal": Medal.BRONZE_FUNNY, "min": 2, "per_round": 0.3},
	{"id": "plank", "title": "Walk the plank", "text": "Hit by a cannon %d times", "medal": Medal.BRONZE_FUNNY, "min": 2},
	{"id": "drowned", "title": "Forgot to breathe", "text": "Drowned %d times", "medal": Medal.BRONZE_FUNNY, "min": 2},
	{"id": "cockroach", "title": "Cockroach", "text": "%d s alive in sudden death", "medal": Medal.SILVER_FEAT, "min": 1, "per_round": 330.0, "scale": 10},
	{"id": "darts", "title": "Sharpshooter", "text": "%d dart hits", "medal": Medal.SILVER_FEAT, "min": 2, "per_round": 0.3},
	{"id": "first_out", "title": "First out", "text": "Died first %d times", "medal": Medal.BRONZE_FUNNY, "min": 2, "per_round": 0.6},
	{"id": "bricks", "title": "Demolition", "text": "%d bricks broken", "medal": Medal.SILVER_FEAT, "min": 1, "per_round": 11.5},
	{"id": "bombs", "title": "Bomb factory", "text": "%d bombs placed", "medal": Medal.SILVER_FEAT, "min": 1, "per_round": 19.0},
	{"id": "power_ups", "title": "Collector", "text": "%d power-ups taken", "medal": Medal.SILVER_FEAT, "min": 1, "per_round": 5.5},
	{"id": "pushes", "title": "Bully", "text": "%d bombs pushed", "medal": Medal.SILVER_FEAT, "min": 3, "per_round": 1.8},
	{"id": "items", "title": "Gadget fan", "text": "%d items used", "medal": Medal.SILVER_FEAT, "min": 1, "per_round": 1.7},
]


class Line:
	extends RefCounted
	var kills := 0
	var own_goals := 0
	var deaths := 0
	var hammer_kills := 0
	var mine_kills := 0
	var pineapple_kills := 0
	var trap_kills := 0
	var revenges := 0
	var multi_kills := 0
	var kamikazes := 0
	var leader_kills := 0
	var wall_wins := 0
	var wall_deaths := 0
	var cannon_deaths := 0
	var drown_deaths := 0
	var first_outs := 0
	var bombs := 0
	var bricks := 0
	var power_ups := 0
	var pushes := 0
	var items := 0
	var dart_hits := 0
	var round_wins := 0
	var sudden_death_time := 0.0
	var was_last := false
	var _died_at := -1.0
	var _blast_at := -1.0
	var _blast_kills := 0
	var _own_goal_at := -1.0


var lines: Dictionary[int, Line] = {}
## (killer, victim) -> kills.
var kills_between: Dictionary[Vector2i, int] = {}
var rounds := 0
var duration := 0.0
var _last_killer_of: Dictionary[int, int] = {}
var _round_ids: Array[int] = []
## Round time of this round's first death (-1: none yet): a blast can kill several at once.
var _first_death_at := -1.0
## Alone at the top of the scores after the last round (0: nobody).
var _leader := 0
var _last_death_cause := Cause.BOMB


func line(peer_id: int) -> Line:
	if not lines.has(peer_id):
		lines[peer_id] = Line.new()
	return lines[peer_id]


func start_round(ids: Array[int]) -> void:
	_round_ids = ids.duplicate()
	_first_death_at = -1.0
	for peer_id: int in ids:
		line(peer_id)._died_at = -1.0
		line(peer_id)._blast_at = -1.0
		line(peer_id)._blast_kills = 0
		line(peer_id)._own_goal_at = -1.0


## killer: 0 when nobody (a wall, a cannon); the victim itself for an own goal.
## Owners along a chain of bombs, each run of the same owner merged into one.
static func chain_story(owners: Array[int]) -> Array[int]:
	var story: Array[int] = []
	for owner_id: int in owners:
		if story.is_empty() or story.back() != owner_id:
			story.append(owner_id)
	return story


func add_death(victim: int, killer: int, cause: Cause, round_time: float, sudden_death_at: float) -> void:
	var dead := line(victim)
	if dead._died_at >= 0.0:
		return
	dead._died_at = round_time
	dead.deaths += 1
	if _first_death_at < 0.0 or round_time == _first_death_at:
		_first_death_at = round_time
		dead.first_outs += 1
	dead.sudden_death_time += maxf(round_time - sudden_death_at, 0.0)
	_last_death_cause = cause
	if cause == Cause.WALL:
		dead.wall_deaths += 1
	elif cause == Cause.CANNON:
		dead.cannon_deaths += 1
	elif cause == Cause.DROWN:
		dead.drown_deaths += 1
	if killer == 0:
		return
	if killer == victim:
		dead.own_goals += 1
		dead._own_goal_at = round_time
		if dead._blast_at == round_time:
			dead.kamikazes += 1
		return
	var hunter := line(killer)
	hunter.kills += 1
	if victim == _leader:
		hunter.leader_kills += 1
	# Deaths from one blast share the same round time.
	if hunter._blast_at == round_time:
		hunter._blast_kills += 1
	else:
		hunter._blast_at = round_time
		hunter._blast_kills = 1
	if hunter._blast_kills == 2:
		hunter.multi_kills += 1
	if hunter._blast_kills == 1 and hunter._own_goal_at == round_time:
		hunter.kamikazes += 1
	if cause == Cause.HAMMER:
		hunter.hammer_kills += 1
	elif cause == Cause.MINE:
		hunter.mine_kills += 1
	elif cause == Cause.PINEAPPLE:
		hunter.pineapple_kills += 1
	elif cause == Cause.TRAP:
		hunter.trap_kills += 1
	var pair := Vector2i(killer, victim)
	kills_between[pair] = kills_between.get(pair, 0) + 1
	if _last_killer_of.get(killer, 0) == victim:
		hunter.revenges += 1
		_last_killer_of.erase(killer)
	_last_killer_of[victim] = killer


func end_round(winners: Array[int], round_time: float, sudden_death_at: float, scores: Dictionary[int, int]) -> void:
	rounds += 1
	duration += round_time
	if winners.size() == 1 and _last_death_cause == Cause.WALL and _first_death_at >= 0.0:
		line(winners[0]).wall_wins += 1
	for peer_id: int in _round_ids:
		var player := line(peer_id)
		if winners.has(peer_id):
			player.round_wins += 1
		if player._died_at < 0.0:
			player.sudden_death_time += maxf(round_time - sudden_death_at, 0.0)
	if _round_ids.size() >= 2:
		var lowest := 1 << 30
		var lowest_id := 0
		var tied := false
		for peer_id: int in _round_ids:
			var score: int = scores.get(peer_id, 0)
			if score < lowest:
				lowest = score
				lowest_id = peer_id
				tied = false
			elif score == lowest:
				tied = true
		if not tied:
			line(lowest_id).was_last = true
	_leader = 0
	var highest := 0
	for peer_id: int in scores:
		if scores[peer_id] > highest:
			highest = scores[peer_id]
			_leader = peer_id
		elif scores[peer_id] == highest:
			_leader = 0


func rekey(old_id: int, new_id: int) -> void:
	if lines.has(old_id):
		lines[new_id] = lines[old_id]
		lines.erase(old_id)
	var moved: Dictionary[Vector2i, int] = {}
	for pair: Vector2i in kills_between:
		var key := Vector2i(new_id if pair.x == old_id else pair.x, new_id if pair.y == old_id else pair.y)
		moved[key] = kills_between[pair]
	kills_between = moved
	var killers: Dictionary[int, int] = {}
	for victim: int in _last_killer_of:
		var killer := _last_killer_of[victim]
		killers[new_id if victim == old_id else victim] = new_id if killer == old_id else killer
	_last_killer_of = killers
	if _leader == old_id:
		_leader = new_id
	var index := _round_ids.find(old_id)
	if index >= 0:
		_round_ids[index] = new_id


func value_of(award_id: String, peer_id: int, winner_id: int, ids: Array[int]) -> int:
	var player := line(peer_id)
	match award_id:
		"flawless":
			return 1 if peer_id == winner_id and rounds >= 2 and player.round_wins == rounds else 0
		"remontada":
			return 1 if peer_id == winner_id and player.was_last else 0
		"hammer":
			return player.hammer_kills
		"multi_kill":
			return player.multi_kills
		"kamikaze":
			return player.kamikazes
		"revenge":
			return player.revenges
		"nemesis":
			# With two players it would only repeat Hunter.
			return kills_between.get(Vector2i(peer_id, favourite_victim(peer_id, ids)), 0) if ids.size() > 2 else 0
		"kingslayer":
			return player.leader_kills
		"last_second":
			return player.wall_wins
		"hunter":
			return player.kills
		"oops":
			return player.own_goals
		"pacifist":
			return player.round_wins if player.kills == 0 else 0
		"mines":
			return player.mine_kills
		"pineapples":
			return player.pineapple_kills
		"trapper":
			return player.trap_kills
		"crushed":
			return player.wall_deaths
		"plank":
			return player.cannon_deaths
		"drowned":
			return player.drown_deaths
		"cockroach":
			return floori(player.sudden_death_time * 10.0)
		"darts":
			return player.dart_hits
		"first_out":
			return player.first_outs
		"bricks":
			return player.bricks
		"bombs":
			return player.bombs
		"power_ups":
			return player.power_ups
		"pushes":
			return player.pushes
		"items":
			return player.items
	return 0


func awards(ids: Array[int], winner_id: int, limit: int = MAX_AWARDS) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for award: Dictionary in AWARDS:
		var best_id := 0
		var best := 0
		var second := 0
		for peer_id: int in ids:
			var value := value_of(award["id"], peer_id, winner_id, ids)
			if value > best:
				best_id = peer_id
				second = best
				best = value
			elif value > second:
				second = value
		if best_id == 0 or best < needed(award) or best < second * LEAD_RATIO:
			continue
		var entry := {"id": award["id"], "title": award["title"],
				"text": award_text(award, best / int(award.get("scale", 1))), "peer_id": best_id,
				"medal": award["medal"]}
		if award["id"] == "nemesis":
			entry["victim"] = favourite_victim(best_id, ids)
		found.append(entry)
	# AWARDS is in priority order: first one award for each player, then the rest in order.
	var picked: Array[Dictionary] = []
	var count: Dictionary[int, int] = {}
	for award: Dictionary in found:
		if picked.size() < limit and not count.has(int(award["peer_id"])):
			picked.append(award)
			count[int(award["peer_id"])] = 1
	for award: Dictionary in found:
		var peer_id := int(award["peer_id"])
		if picked.size() < limit and not picked.has(award) and count[peer_id] < MAX_AWARDS_PER_PLAYER:
			picked.append(award)
			count[peer_id] += 1
	picked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return found.find(a) < found.find(b))
	return picked


func needed(award: Dictionary) -> int:
	var scaled := ceili(float(award.get("per_round", 0.0)) * maxi(rounds, MIN_SCALED_ROUNDS))
	return maxi(int(award["min"]), scaled)


static func award_text(award: Dictionary, shown: int) -> String:
	var text: String = award.get("plural", award["text"]) if shown != 1 else award["text"]
	return text % shown if text.contains("%d") else text


func favourite_victim(killer: int, ids: Array[int]) -> int:
	var best_id := 0
	var best := 0
	for victim: int in ids:
		var count: int = kills_between.get(Vector2i(killer, victim), 0)
		if count > best:
			best_id = victim
			best = count
	return best_id


func summary(ids: Array[int], winner_id: int) -> Dictionary:
	var players := {}
	for peer_id: int in ids:
		var player := line(peer_id)
		players[peer_id] = {
			"kills": player.kills,
			"own_goals": player.own_goals,
			"bombs": player.bombs,
			"bricks": player.bricks,
		}
	return {
		"rounds": rounds,
		"duration": duration,
		"awards": awards(ids, winner_id),
		"players": players,
	}
