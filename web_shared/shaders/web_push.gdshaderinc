// WebPusher: things that shove clouds and gas aside. Shared by both renderers.
//
// Nothing is cut away: a point near a pusher looks up what WAS nearer to it, so
// cloud and gas are squeezed outward and slide back as the pusher lets go.
// Each pusher is a tapered capsule: the hole is widest at the head (a ship or
// blast) and narrows to the tail (its wake). Keep in step with WebPusher.gd.

const int intMaxPushers = 8;
const float fltPushReach = 2.2;    // material is moved out to this many hole radii
const float fltPushStretch = 2.05; // most that pushing can squeeze distances by

uniform int intPusherCount = 0;
uniform vec4 vc4PushHeadArray[intMaxPushers];  // xyz = scene position, w = hole radius
uniform vec4 vc4PushTailArray[intMaxPushers];  // the same at the end of the wake
uniform float fltPushChangeArray[intMaxPushers]; // 0..1, how fast it is changing

struct Push {
	vec3 vc3From;     // where the material at this point came from
	float fltHole;    // metres to the edge of the hole, > 0 inside it
	float fltEdge;    // 0 in a hole, rising to 1 a little way outside
	float fltNear;    // metres to where pushing starts, <= 0 inside
	float fltChange;  // 0..1, how much this place is changing right now
};

Push push_at(vec3 vc3P) {
	Push objPush = Push(vc3P, -1e9, 1.0, 1e9, 0.0);
	for (int intI = 0; intI < intMaxPushers; intI++) {
		if (intI >= intPusherCount) {
			break;
		}
		vec4 vc4Head = vc4PushHeadArray[intI];
		vec4 vc4Tail = vc4PushTailArray[intI];
		vec3 vc3Wake = vc4Tail.xyz - vc4Head.xyz;
		float fltAlong = clamp(dot(objPush.vc3From - vc4Head.xyz, vc3Wake) / max(dot(vc3Wake, vc3Wake), 1e-4), 0.0, 1.0);
		vec3 vc3Axis = vc4Head.xyz + vc3Wake * fltAlong;
		float fltRadius = max(mix(vc4Head.w, vc4Tail.w, fltAlong), 1e-3);
		vec3 vc3Out = objPush.vc3From - vc3Axis;
		float fltDist = max(length(vc3Out), 1e-4);
		objPush.fltNear = min(objPush.fltNear, fltDist - fltRadius * fltPushReach);
		if (fltDist >= fltRadius * fltPushReach) {
			continue;
		}
		// Hole edge .. reach now holds what was between the axis and the reach.
		float fltBefore = max(fltDist - fltRadius, 0.0) * fltPushReach / (fltPushReach - 1.0);
		objPush.vc3From = vc3Axis + vc3Out / fltDist * fltBefore;
		objPush.fltHole = max(objPush.fltHole, fltRadius - fltDist);
		objPush.fltEdge = min(objPush.fltEdge, smoothstep(0.0, 0.35, fltDist / fltRadius - 1.0));
		objPush.fltChange = max(objPush.fltChange, fltPushChangeArray[intI]);
	}
	return objPush;
}

// Metres that are safe to skip, from the distance at the place looked up.
float push_distance(float fltDistance, Push objPush) {
	if (fltDistance <= 0.0) {
		return max(fltDistance, objPush.fltHole);
	}
	return max(max(min(fltDistance, objPush.fltNear), fltDistance / fltPushStretch), objPush.fltHole);
}
