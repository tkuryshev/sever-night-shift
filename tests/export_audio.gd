extends SceneTree
## Записывает синтезированные звуки игры в WAV:  godot --headless --path . -s res://tests/export_audio.gd -- <папка>
const GameAudio = preload("res://scripts/game/audio.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var out := "user://audio"
	if OS.get_cmdline_user_args().size() > 0:
		out = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(out)
	var audio := GameAudio.new()
	root.add_child(audio)
	await process_frame
	for name: String in audio.all_players():
		var wav: AudioStreamWAV = audio.all_players()[name].stream.duplicate()
		if wav.loop_mode == AudioStreamWAV.LOOP_FORWARD:
			var data := wav.data.duplicate()
			while data.size() < GameAudio.RATE * 2 * 4:   # не менее 4 с для прослушивания
				data.append_array(wav.data)
			wav.data = data
			wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
		wav.save_to_wav(out.path_join(name + ".wav"))
		print(name)
	quit()
