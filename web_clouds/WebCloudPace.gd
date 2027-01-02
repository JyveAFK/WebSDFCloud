class_name WebCloudPace
extends RefCounted
## Holds a frame rate for WebCloudRenderer by drawing the clouds with less detail
## when frames run late, and with more again once there is room.
##
## Under a cap nothing says how much time is to spare, and a browser won't tell
## either. So more detail is only ever tried out, after a good while of steady
## frames. If frames run late it goes back, and waits twice as long to try again.

## Share of the cloud resolution, and how many steps of quality lower. In the
## order they are given up: what shows least goes first.
const varLevelArray: Array = [[1.0, 0], [0.85, 0], [0.7, 0], [0.7, 1], [0.55, 1], [0.55, 2], [0.45, 2]]
## Frames are judged over this long at a time.
const fltJudgeSeconds := 1.0
## After a change, until the blending between frames has settled.
const fltSettleSeconds := 0.4
## At the start, while shaders warm up and a loading screen lifts.
const fltStartSeconds := 3.0
## Below this share of the wanted rate, frames are late.
const fltLateShare := 0.93
const fltFirstWait := 20.0
const fltLongestWait := 300.0
## How long more detail must hold before it counts as kept.
const fltTrialSeconds := 6.0
## When less detail did not help, something else is slow: leave the clouds alone
## for this long.
const fltGiveUpSeconds := 60.0

var intLevel: int = 0
## Frames a second over the last second or so, 0 until known.
var fltMeasuredFps: float = 0.0
## Something happened to the level just now, in words, for the console.
var strNews: String = ""

var _fltTime: float = 0.0
var _intFrames: int = 0
var _fltLongest: float = 0.0
var _fltSettle: float = fltStartSeconds
var _fltSteady: float = 0.0
var _fltWait: float = fltFirstWait
var _bolTrial: bool = false
var _bolLastGap: bool = false
var _fltRest: float = 0.0
## Where the present run of late frames began, and how long frames took there.
var _intLateLevel: int = -1
var _fltLateSeconds: float = 0.0


func restart() -> void:
	intLevel = 0
	fltMeasuredFps = 0.0
	_fltWait = fltFirstWait
	_fltRest = 0.0
	_bolTrial = false
	_intLateLevel = -1
	_begin()


## Forget the frames measured so far, for a moment that says nothing about speed.
func skip() -> void:
	_begin()
	_fltSettle = maxf(_fltSettle, fltSettleSeconds)


## Call every frame. Gives true when intLevel has changed.
func update(fltSeconds: float, fltWantedFps: float) -> bool:
	strNews = ""
	# One long gap is a hidden tab or something loading. Two in a row are slow frames.
	var bolGap := fltSeconds > 0.5
	if bolGap and not _bolLastGap:
		_bolLastGap = true
		skip()
		return false
	_bolLastGap = bolGap
	if _fltSettle > 0.0:
		_fltSettle -= fltSeconds
		return false
	_fltTime += fltSeconds
	_intFrames += 1
	_fltLongest = maxf(_fltLongest, fltSeconds)
	if _fltTime < fltJudgeSeconds or _intFrames < 3:
		return false
	var fltTook := _fltTime
	# Without the longest: one hitch is not a slow scene.
	var fltEach := (_fltTime - _fltLongest) / (_intFrames - 1)
	fltMeasuredFps = 1.0 / fltEach
	_begin()
	if _fltRest > 0.0:
		_fltRest -= fltTook
		return false
	if fltMeasuredFps < fltWantedFps * fltLateShare:
		return _less(fltEach, fltWantedFps)
	_intLateLevel = -1
	_fltSteady += fltTook
	if _bolTrial and _fltSteady >= fltTrialSeconds:
		_bolTrial = false
		_fltWait = fltFirstWait
	# Well above the wanted rate (no cap): there is room for certain.
	var bolRoom := fltMeasuredFps > fltWantedFps * 1.5
	if intLevel > 0 and _fltSteady >= (fltTrialSeconds if bolRoom else _fltWait):
		_bolTrial = true
		return _go_to(intLevel - 1, "trying more detail")
	return false


func _less(fltEach: float, fltWantedFps: float) -> bool:
	var intLast := varLevelArray.size() - 1
	_fltSteady = 0.0
	if _bolTrial:
		_bolTrial = false
		_fltWait = minf(_fltWait * 2.0, fltLongestWait)
		return _go_to(mini(intLevel + 1, intLast), "too slow, back to less detail for %.0f s" % _fltWait)
	if _intLateLevel < 0:
		_intLateLevel = intLevel
		_fltLateSeconds = fltEach
	elif intLevel >= _intLateLevel + 3 and fltEach > _fltLateSeconds * 0.92:
		_fltRest = fltGiveUpSeconds
		var intBack := _intLateLevel
		_intLateLevel = -1
		return _go_to(intBack, "less detail did not help, so the clouds are not what is slow")
	if intLevel >= intLast:
		return false
	# Far off: two steps at once.
	var intStep := 2 if fltMeasuredFps < fltWantedFps * 0.6 else 1
	return _go_to(mini(intLevel + intStep, intLast), "%.0f fps, less detail" % fltMeasuredFps)


func _go_to(intWanted: int, strWhy: String) -> bool:
	var bolChanged := intWanted != intLevel
	intLevel = intWanted
	strNews = strWhy
	fltMeasuredFps = 0.0
	_fltSteady = 0.0
	skip()
	return bolChanged


func _begin() -> void:
	_fltTime = 0.0
	_fltLongest = 0.0
	_intFrames = 0
