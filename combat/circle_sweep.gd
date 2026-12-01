class_name CircleSweep
extends RefCounted

var _contacts: Dictionary[int, bool] = {}


func clear() -> void:
	_contacts.clear()


func detect(
	from: Vector2, to: Vector2, radius: float, hurtboxes: Array[Hurtbox],
) -> Array[Contact]:
	var hits: Array[Contact] = []
	var contacts: Dictionary[int, bool] = {}
	for hurtbox: Hurtbox in hurtboxes:
		if not is_instance_valid(hurtbox) or hurtbox.collision.disabled:
			continue
		var shape := hurtbox.collision.shape as CircleShape2D
		assert(shape != null, "Circle sweeps require a CircleShape2D.")
		var center := hurtbox.collision.global_position
		var target_radius := shape.radius * absf(hurtbox.collision.global_scale.x)
		var reach := radius + target_radius
		var id := hurtbox.get_instance_id()
		if to.distance_squared_to(center) <= reach * reach:
			contacts[id] = true
		var starts_inside := from.distance_squared_to(center) <= reach * reach
		if starts_inside and _contacts.has(id):
			continue
		var fraction := 0.0
		if not starts_inside:
			if from == to:
				continue
			fraction = Geometry2D.segment_intersects_circle(from, to, center, reach)
			if fraction < 0.0:
				continue

		var contact := Contact.new()
		contact.hurtbox = hurtbox
		contact.id = id
		contact.fraction = fraction
		contact.center = from.lerp(to, fraction)
		contact.normal = center.direction_to(contact.center)
		if contact.normal == Vector2.ZERO:
			contact.normal = to.direction_to(from)
		var surface_normal := contact.normal if contact.normal != Vector2.ZERO else Vector2.RIGHT
		contact.point = center + surface_normal * target_radius
		hits.append(contact)

	_contacts = contacts
	hits.sort_custom(_comes_before)
	return hits


static func _comes_before(left: Contact, right: Contact) -> bool:
	if left.fraction == right.fraction:
		return left.id < right.id
	return left.fraction < right.fraction


class Contact:
	var hurtbox: Hurtbox
	var id: int
	var fraction: float
	var center: Vector2
	var point: Vector2
	var normal: Vector2
