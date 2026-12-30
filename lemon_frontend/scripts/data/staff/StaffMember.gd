class_name StaffMember
extends Resource

# One hire in the Staff tab. The catalog is the .tres files beside this script.

enum STAFF_ID { SERVER, ADVERTISER }

@export var id: STAFF_ID = STAFF_ID.SERVER
@export var display_name: String = ""
@export_multiline var blurb: String = ""
@export var wage: float = 0.0
@export_file var icon: String = ""
