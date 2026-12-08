class_name CloudNoise
## The cloud noise of sky.gdshader / cloud_noise.gdshaderinc, on the CPU, so gameplay (rain) can ask
## whether a cloud is overhead. Keep the hash, perlin and fbm in step with those shaders.
## The hash avoids sin(), so the GPU and CPU agree closely enough.


static func _fract(v: Vector3) -> Vector3: return v - v.floor()


static func _hash33(p: Vector3) -> Vector3:
	p = _fract(p * Vector3(0.1031, 0.1030, 0.0973))
	p += Vector3.ONE * p.dot(Vector3(p.y, p.x, p.z) + Vector3.ONE * 33.33)
	var h := _fract(Vector3(p.x + p.y, p.x + p.x, p.y + p.x) * Vector3(p.z, p.y, p.x))
	return (h * 2.0 - Vector3.ONE + Vector3.ONE * 1e-4).normalized()


static func _corner(i: Vector3, f: Vector3, o: Vector3) -> float:
	return _hash33(i + o).dot(f - o)


## 3D Perlin noise, roughly -0.5..0.5.
static func perlin(p: Vector3) -> float:
	var i := p.floor()
	var f := p - i
	var u := f * f * f * (f * (f * 6.0 - Vector3.ONE * 15.0) + Vector3.ONE * 10.0)
	var x00 := lerpf(_corner(i, f, Vector3(0, 0, 0)), _corner(i, f, Vector3(1, 0, 0)), u.x)
	var x10 := lerpf(_corner(i, f, Vector3(0, 1, 0)), _corner(i, f, Vector3(1, 1, 0)), u.x)
	var x01 := lerpf(_corner(i, f, Vector3(0, 0, 1)), _corner(i, f, Vector3(1, 0, 1)), u.x)
	var x11 := lerpf(_corner(i, f, Vector3(0, 1, 1)), _corner(i, f, Vector3(1, 1, 1)), u.x)
	return lerpf(lerpf(x00, x10, u.y), lerpf(x01, x11, u.y), u.z)


static func fbm(p: Vector3) -> float:
	var sum := 0.0
	var amp := 0.5
	for i in 4:
		sum += amp * perlin(p)
		p = p * 2.03 + Vector3(17.1, 9.3, 3.7)
		amp *= 0.5
	return sum


## Same curve as the shaders: a lower threshold lets more of the noise count as cloud.
static func threshold(cover: float) -> float:
	return lerpf(0.35, -0.55, pow(cover, 1.5))
