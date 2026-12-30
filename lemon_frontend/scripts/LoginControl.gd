extends Node

# Login gate: emailed one-time code, local session, then the game panel.

@onready var _login_panel: Control = $GameView/LoginPanel
@onready var _otp_panel: Control = $GameView/OtpPanel
@onready var _game_panel: Control = $GameView/GamePanel
@onready var _email_field: LineEdit = $GameView/LoginPanel/EmailField
@onready var _otp_field: LineEdit = $GameView/OtpPanel/OtpField
@onready var _login_button: Button = $GameView/LoginPanel/LoginButton
@onready var _otp_submit_button: Button = $GameView/OtpPanel/OtpSubmitButton
@onready var _back_to_login_button: Button = $GameView/OtpPanel/BackToLoginButton

const OTP_LENGTH: int = 6

func _ready() -> void:
	GameNet.login_status_changed.connect(_on_login_status_changed)
	_login_button.pressed.connect(_on_login_pressed)
	_otp_submit_button.pressed.connect(_on_otp_submit_pressed)
	_back_to_login_button.pressed.connect(_on_return_to_login_pressed)
	_show_panel(null)
	_set_lockout(true)
	GameNet.try_load_local_session()

func _set_lockout(locked: bool) -> void:
	_login_button.disabled = locked
	_otp_submit_button.disabled = locked
	_email_field.editable = not locked
	_otp_field.editable = not locked

func _show_panel(panel: Control) -> void:
	_login_panel.visible = panel == _login_panel
	_otp_panel.visible = panel == _otp_panel
	_game_panel.visible = panel == _game_panel

func _on_login_status_changed(status: GameNet.LOGIN_STATUS) -> void:
	_set_lockout(false)
	match status:
		GameNet.LOGIN_STATUS.LOGGED_OUT:
			_show_panel(_login_panel)
			_email_field.text = ""
			_otp_field.text = ""
		GameNet.LOGIN_STATUS.OTP_AWAIT:
			_show_panel(_otp_panel)
			_otp_field.text = ""
			_otp_field.grab_focus()
		GameNet.LOGIN_STATUS.LOGGED_IN:
			_show_panel(_game_panel)

func _on_login_pressed() -> void:
	var email: String = _email_field.text.strip_edges()
	if email.is_empty():
		return
	_set_lockout(true)
	GameNet.request_email_otp(email)

func _on_otp_submit_pressed() -> void:
	var code: String = _otp_field.text.strip_edges()
	if code.length() != OTP_LENGTH or not code.is_valid_int():
		return
	_set_lockout(true)
	GameNet.verify_otp_code(code)

func _on_return_to_login_pressed() -> void:
	GameNet.login_status = GameNet.LOGIN_STATUS.LOGGED_OUT
