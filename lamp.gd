extends OmniLight3D

## Any lamp registers itself as a light the moment it enters the tree, and is
## auto-removed from the group when freed. This is the whole discovery contract:
## no manager, no registry, no signal — just group membership. (Revisit seam: if
## lamps ever toggle off without being freed, remove_from_group on hide here.)
func _ready() -> void:
	add_to_group("lights")
