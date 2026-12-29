extends "res://tests/kogado_hy/test_hy_launcher.gd"
## Actual generated authored Album through the normal hosted viewport.
## Prove the already selected tab's ordinary matched release is a no-op,
## not a fabricated fresh paint. Raw and semantic adapters use same source.
const NoopActionEvents := preload("res://tools/runtime_compare/drivers/hy_action_events.gd")
var rows := []

func _initialize() -> void:
	call_deferred("_run_local")

func offer_when_ready(session: RefCounted) -> Dictionary:
	var limit := Time.get_ticks_msec()+5000
	while Time.get_ticks_msec()<limit:
		var view: Dictionary = session.observe()
		if not view.is_empty() and not view.get("candidates", PackedStringArray()).is_empty():
			return view
		await process_frame
	return {}

func no_op(session: RefCounted, p: KogadoHyMainPlayer, page: int, raw: bool) -> bool:
	var action: String = "talbummenu.pagebtn%d" % (page+1) if raw else HyExtraUiRenderer.ALBUM_PAGES[page]
	var semantic: String = HyExtraUiRenderer.ALBUM_PAGES[page]
	var view: Dictionary = session.observe()
	if not view.get("candidates", PackedStringArray()).has(action):
		_check(false,"actual selected-page callback offered "+action)
		return false
	var captured := {}
	var dispatch := []
	var on_release := func(scope: StringName, name: String) -> void:
		if scope==&"album" and name==semantic:
			captured.seq=p.framebuffer.perf_submit_sequence
			captured.projection=p.framebuffer.submitted_input_projection
			captured.pixels=p.framebuffer.surface.image.get_data()
			captured.count=int(captured.get("count",0))+1
	var on_dispatch := func(name: String,result: String) -> void:
		dispatch.append([name,result])
	p._forms.pointer_release_received.connect(on_release)
	p._forms.album_pointer_dispatched.connect(on_dispatch)
	var receipt: Dictionary=await session.submit(view.ticket,action)
	p._forms.pointer_release_received.disconnect(on_release)
	p._forms.album_pointer_dispatched.disconnect(on_dispatch)
	var expected := {"scene":"album","selection":"page_%d"%(page+1)}
	var ok:bool=receipt.get("kind")=="action" and receipt.get("accepted")==action and receipt.get("state")==expected
	_check(ok,"actual selected page receipt and independently same state "+action)
	_check(captured.get("count",0)==1 and dispatch==[[semantic,"album_page_%d"%page]],"exact one genuine matched release/callback")
	var retained:bool=not captured.is_empty() and captured.seq==p.framebuffer.perf_submit_sequence \
		and captured.projection==p.framebuffer.submitted_input_projection and captured.projection>0 \
		and captured.pixels==p.framebuffer.surface.image.get_data()
	_check(retained and not p.extra_ui_renderer.album_has_capture(),"no fabricated post-release paint and exact previous projection "+action)
	if raw:
		var audio:Dictionary=receipt.get("action_events",{})
		_check(audio == {"status":"observed","starts":[],
			"roles":{"status":"observed","starts":[]}},
			"independently closed known-empty generated START/role packet on true retained no-op")
	rows.append({"profile":"raw" if raw else "semantic","page":page,"accepted":ok,"retained":retained})
	return ok and retained

func run_case(raw: bool) -> void:
	var temp:=DirAccess.create_temp("urgal-hy-album-noop")
	if temp==null:
		_check(false,"isolated generated folder")
		return
	var game:=temp.get_current_dir().path_join("game")
	_make_title_offer_fixture(game,true,false,-1,false,true,"","open",-1,{},"identity_open")
	var host:=LAUNCHER.instantiate() as UrgalLauncher
	host.save_root=temp.get_current_dir().path_join("saves")
	root.add_child(host)
	if not host.boot_game_dir(game).ok:
		_check(false,"real hosted generated Album fixture boot")
		host.queue_free()
		await process_frame
		return
	var p:=host.active_player as KogadoHyMainPlayer
	var source:=FileAccess.get_sha256(game.path_join("FixtureRuntime.exe")) if raw else ""
	var session:=OwnedPointerSession.new(host,Callable(),1200,false,false,false,false,
		true,Callable(),Callable(),true,false,false,source,false,raw,false,raw)
	var offer:=await offer_when_ready(session)
	var enter: Dictionary
	if not offer.is_empty():
		enter=await session.submit(offer.ticket,"ttitlemenu.btnalbum" if raw else "album")
	_check(enter.get("kind")=="action" and enter.get("state")=={"scene":"album","selection":"page_1"},
		"normal Title->Album through actual raw/semantic action")
	if p.app_state==p.AppState.ALBUM_MENU:
		# The full-frame legacy media policy must not offer a retained-only
		# action; its other ordinary actions remain discoverable.
		var full:=OwnedPointerSession.new(host,Callable(),1200,false,false,false,false,
			true,Callable(),Callable(),true,false,true)
		var full_view:=full.observe()
		_check(not full_view.get("candidates",PackedStringArray()).has("album_page_one") and
			full_view.get("candidates",PackedStringArray()).has("album_page_two"),
			"full fresh-frame profile cannot spend retained-only no-op")
		var stable:=func()->bool: return host.active_player==p
		var events:=NoopActionEvents.new()
		events.attach(p,stable,true,true)
		events.accepted()
		var seq:=p.framebuffer.perf_submit_sequence
		var projection:=p.framebuffer.submitted_input_projection
		_check(events.finish(seq).get("status","")=="incomplete" and
			events.finish_retained(seq,-1).get("status","")=="incomplete" and
			events.finish_retained(seq,0).get("status","")=="incomplete" and
			events.finish_retained(seq,projection+1).get("status","")=="incomplete" and
			events.finish_retained(seq+1,projection).get("status","")=="incomplete",
			"fresh-frame START closure cannot substitute stale or false sequence/projection")
		events.detach()
		events=NoopActionEvents.new()
		events.attach(p,stable)
		events.accepted()
		_check(events.finish_retained(seq,projection).get("status","")=="incomplete",
			"legacy full action event window refuses retained closure")
		events.detach()
		var same1:=await no_op(session,p,0,raw)
		var page:=session.observe()
		var other:=await session.submit(page.ticket,"talbummenu.pagebtn2" if raw else "album_page_two")
		_check(other.get("kind")=="action" and other.get("state")=={"scene":"album","selection":"page_2"},
			"ordinary real different-page action remains ready")
		var same2:=await no_op(session,p,1,raw)
		# A fresh unrelated bare CPU upload is not a retained input projection.
		if same1 and same2:
			var name:="talbummenu.pagebtn2" if raw else "album_page_two"
			var stale:=session.observe()
			p.framebuffer.present()
			var refused:Dictionary=await session.submit(stale.ticket,name)
			_check(refused.is_empty(),"stale actual no-op ticket cannot spend after bare CPU upload")
			p._render_current_state()
			var fault:=session.observe()
			# Bounded adversarial control: a separate *real but unbound*
			# CPU upload after no-op callback invalidates the exact projection.
			var inject:=func(_name: String,_result: String)->void: p.framebuffer.present()
			p._forms.album_pointer_dispatched.connect(inject)
			p.set_process(false)
			var lost:Dictionary=await session.submit(fault.ticket,name)
			p.set_process(true)
			p._forms.album_pointer_dispatched.disconnect(inject)
			_check(lost.get("kind","")!="action","unbound post-release projection cannot certify no-op")
			p._render_current_state()
			var duplicate:=session.observe()
			var duplicate_release:=func(_name: String,_result: String)->void:
				p._forms.pointer_release_received.emit(&"album","album_page_two")
			p._forms.album_pointer_dispatched.connect(duplicate_release)
			var twice:Dictionary=await session.submit(duplicate.ticket,name)
			p._forms.album_pointer_dispatched.disconnect(duplicate_release)
			_check(twice.get("kind","")!="action","duplicate receipt cannot certify no-op")
			p._render_current_state()
			var retired:=session.observe()
			var retire:=func(_name: String,_result: String)->void: host.stop_game()
			p._forms.album_pointer_dispatched.connect(retire)
			var ending:Dictionary=await session.submit(retired.ticket,name)
			_check(ending.get("kind","")!="action" and host.active_player==null and
				session.observe().is_empty(),
				"true closed callback followed by retiring its owner cannot certify a retained action")
	host.stop_game()
	host.queue_free()
	await process_frame
	temp=null

func _run_local() -> void:
	root.size=Vector2i(640,480)
	await run_case(false)
	await run_case(true)
	print("HY_ALBUM_NOOP ",JSON.stringify({"failures":failures,"rows":rows}))
	quit(int(failures>0))
