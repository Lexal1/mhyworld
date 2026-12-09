class_name StructureSpawn extends Resource
## An entity a StructureData puts into the world once per copy of the build (e.g. the fountain's bucket).
## Each copy spawns it only the first time it generates, so it doesn't come back after being taken.

@export var scene: PackedScene ## Root must be an Entity.
@export var cell := Vector3i.ZERO ## Cell of the saved build (before rotation) it appears in.
@export var offset := Vector3(0.5, 0.2, 0.5) ## Where in that cell, from its lower corner.
