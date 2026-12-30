extends Node

# Networking for the profile: local session token, server fetch and sync, and
# the email OTP login. PlayerData owns the save shape; this file only moves it.

enum LOGIN_STATUS { LOGGED_OUT, OTP_AWAIT, LOGGED_IN }

signal login_status_changed(status: LOGIN_STATUS)
signal sync_completed(is_success: bool, server_message: String)

const DEBUG_URL: String = "http://127.0.0.1:5212/api"
const PROD_URL: String = "https://godot-lemons-production.up.railway.app/api"
const SAVE_PATH: String = "user://session_auth.cfg"
const HTTP_TIMEOUT: float = 20.0

var base_url: String = PROD_URL
var session_token: String = ""
var player_email: String = ""
var force_immediate_sync_refire: bool = false

var login_status: LOGIN_STATUS = LOGIN_STATUS.LOGGED_OUT:
	set(value):
		login_status = value
		login_status_changed.emit(value)

var _http_login: HTTPRequest
var _http_verify: HTTPRequest
var _http_fetch: HTTPRequest
var _http_sync: HTTPRequest

func _init() -> void:
	_http_login = _make_worker(_on_otp_request_complete)
	_http_verify = _make_worker(_on_verify_complete)
	_http_fetch = _make_worker(_on_fetch_complete)
	_http_sync = _make_worker(_on_sync_complete)

func _notification(what: int) -> void:
	var leaving: bool = what == NOTIFICATION_APPLICATION_PAUSED \
		or what == NOTIFICATION_APPLICATION_FOCUS_OUT
	if login_status == LOGIN_STATUS.LOGGED_IN and leaving:
		sync_user_data()

func _make_worker(handler: Callable) -> HTTPRequest:
	var worker: HTTPRequest = HTTPRequest.new()
	worker.timeout = HTTP_TIMEOUT
	add_child(worker)
	worker.request_completed.connect(handler)
	return worker

func _authorization_headers() -> PackedStringArray:
	return PackedStringArray(["Authorization: " + session_token])

# --- Local session -------------------------------------------------------

func try_load_local_session() -> void:
	_game_net_print("Loading Local Session...")
	var config: ConfigFile = ConfigFile.new()
	if config.load(SAVE_PATH) != OK:
		_game_net_print("No Local Save Found...")
		login_status = LOGIN_STATUS.LOGGED_OUT
		return
	session_token = str(config.get_value("auth", "session_token", ""))
	player_email = str(config.get_value("auth", "email", ""))
	if session_token.is_empty():
		_game_net_print("Local Session Invalid...")
		_clear_local_session()
		login_status = LOGIN_STATUS.LOGGED_OUT
		return
	_fetch_save_data()

func logout_local_session() -> void:
	_game_net_print("Logging out Local Session...")
	_request_worker(base_url + "/player/logout", HTTPClient.METHOD_POST)
	_clear_local_session()
	login_status = LOGIN_STATUS.LOGGED_OUT

func delete_player_account() -> void:
	_game_net_print("Deleting Player Account...")
	_request_worker(base_url + "/player/delete-account", HTTPClient.METHOD_DELETE)
	_clear_local_session()
	login_status = LOGIN_STATUS.LOGGED_OUT

# A one-shot request whose answer nobody reads (logout, delete).
func _request_worker(url: String, method: HTTPClient.Method) -> void:
	var worker: HTTPRequest = HTTPRequest.new()
	add_child(worker)
	worker.request(url, _authorization_headers(), method)

func _save_local_session() -> void:
	_game_net_print("Saving Local Session...")
	var config: ConfigFile = ConfigFile.new()
	config.set_value("auth", "session_token", session_token)
	config.set_value("auth", "email", player_email)
	config.save(SAVE_PATH)

func _clear_local_session() -> void:
	_game_net_print("Clearing Local Session...")
	session_token = ""
	player_email = ""
	var directory: DirAccess = DirAccess.open("user://")
	if directory != null and directory.file_exists("session_auth.cfg"):
		directory.remove("session_auth.cfg")
	PlayerData._on_logged_out()

# --- Login ---------------------------------------------------------------

func request_email_otp(email: String) -> void:
	_game_net_print("Submitting OTP Request...")
	player_email = email.strip_edges()
	if player_email.is_empty():
		return
	_http_login.request(base_url + "/player/login-or-register", _json_headers(),
		HTTPClient.METHOD_POST, JSON.stringify({"email": player_email}))

func verify_otp_code(code: String) -> void:
	_game_net_print("Verifying OTP Code...")
	_http_verify.request(base_url + "/player/verify-otp", _json_headers(),
		HTTPClient.METHOD_POST, JSON.stringify({"email": player_email, "code": code.strip_edges()}))

func _on_otp_request_complete(_result: int, response_code: int,
		_headers: PackedStringArray, _body: PackedByteArray) -> void:
	if response_code != 200:
		_game_net_print("Login Not Authorized: %d" % response_code)
		login_status = LOGIN_STATUS.LOGGED_OUT
		return
	_game_net_print("OTP Sent! Awaiting...")
	login_status = LOGIN_STATUS.OTP_AWAIT

func _on_verify_complete(_result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	if response_code != 200:
		_game_net_print("OTP Verification Failed: %d" % response_code)
		login_status = LOGIN_STATUS.LOGGED_OUT
		return
	var payload: Dictionary = _parse_json_object(body)
	var profile: Variant = payload.get("profile", null)
	if typeof(profile) != TYPE_DICTIONARY:
		_game_net_print("OTP Verified but the profile was missing.")
		login_status = LOGIN_STATUS.LOGGED_OUT
		return
	_game_net_print("OTP Verified! Logged In!")
	session_token = str(payload.get("token", ""))
	PlayerData.update_from_server_payload(profile)
	_save_local_session()
	login_status = LOGIN_STATUS.LOGGED_IN

# --- Save fetch and sync -------------------------------------------------

func _fetch_save_data() -> void:
	_game_net_print("Fetching Save Data...")
	_http_fetch.request(base_url + "/player/profile", _authorization_headers(), HTTPClient.METHOD_GET)

func _on_fetch_complete(_result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	if response_code == 200:
		_game_net_print("Login Successful!")
		var payload: Dictionary = _parse_json_object(body)
		var profile: Variant = payload.get("profile", null)
		if typeof(profile) == TYPE_DICTIONARY:
			PlayerData.update_from_server_payload(profile)
			login_status = LOGIN_STATUS.LOGGED_IN
			return
		_game_net_print("Profile missing from the login response.")
		login_status = LOGIN_STATUS.LOGGED_OUT
		return
	_game_net_print("Login Failed: %d" % response_code)
	if response_code == 401 or response_code == 404:
		_clear_local_session()
	login_status = LOGIN_STATUS.LOGGED_OUT

func sync_user_data(force_refire: bool = false) -> void:
	_game_net_print("Syncing User Data...")
	if session_token.is_empty():
		return
	if _http_sync.get_http_client_status() == HTTPClient.STATUS_REQUESTING:
		force_immediate_sync_refire = force_refire
		return
	var headers: PackedStringArray = _json_headers()
	headers.append("Authorization: " + session_token)
	_http_sync.request(base_url + "/player/sync", headers, HTTPClient.METHOD_PUT,
		JSON.stringify(PlayerData.serialize_for_sync()))

func _on_sync_complete(_result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	if response_code == 200:
		_game_net_print("Saved Successfully!")
		sync_completed.emit(true, "SUCCESS")
	elif response_code == 401 or response_code == 404:
		_game_net_print("Save Failed, Logging Out: %d" % response_code)
		_clear_local_session()
		login_status = LOGIN_STATUS.LOGGED_OUT
	else:
		_game_net_print("Save Failed, Unknown Error: %d" % response_code)
		sync_completed.emit(false, _parse_server_error(body))
	if force_immediate_sync_refire:
		sync_user_data()

# --- Helpers -------------------------------------------------------------

func _json_headers() -> PackedStringArray:
	return PackedStringArray(["Content-Type: application/json"])

func _parse_json_object(body: PackedByteArray) -> Dictionary:
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}

func _parse_server_error(body: PackedByteArray) -> String:
	var detail: Variant = _parse_json_object(body).get("detail", "")
	return "Network communication failure." if str(detail).is_empty() else str(detail)

func _game_net_print(message: String) -> void:
	print("GAME NET ==> %s" % message)
