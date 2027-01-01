extends RefCounted

## GameSpice Vehicle's API level. The rule for bumping it is on [GSAddonApi].
##
## LEVEL rises by one for anything a game could call that did not exist before. OLDEST is
## raised to LEVEL when something a game could have called is removed or changes meaning,
## because every pack built before that no longer compiles against this addon.

# 1: the baseline (2026-09-26): GSVehicleDef, GSVehicleCatalogue, GSVehicleSeat,
#    GSVehicleTunables, GSVehicleCommand, GSVehicleInstance, GSVehicleSpawner,
#    GSVehicleRide, GSVehicleChassis, GSVehicleWheeled, GSVehicleHover, GSVehicleDriver,
#    GSVehicleNetSync.
# 2: brakes are forces (brake_force and handbrake_force are newtons times the physics step on
#    each wheel; before, Godot read them as an impulse per step); GSVehicleTunables.linear_damp,
#    written onto the body in REPLACE mode; GSVehicleWheeled.step_seconds();
#    GSVehicleCommand.brake_then_reverse() and STOPPED_BELOW (one key to brake and reverse,
#    opt-in); GSVehicleTunables.handbrake_grip_fraction (1.0, no change, by default). OLDEST
#    stays 1: a pack built before compiles and runs, with brakes that now mean their figures.
# 3: what comes off: GSVehicleDamage (parts and wheels as data, to_dict/apply_dict for the
#    wire), GSVehicleBreakage (feels contact and landing hits, burst tyres and lost wheels
#    that drag and pull, mass taken off with a load), GSVehicleDebris (budgeted loose pieces,
#    carve() for a one-piece model), GSVehicleBreakage.harm_gate; GSVehicleWheeled.wheels(), set_wheel_grip(), wheel_grip().
# 4: GSVehicleDebris.carve() sorts its triangles in GameSpice Sim's GSSimMeshCut.
# 5: GSVehicleBatch (its native_drive): the spawner drives stock vehicles in one GSSimVehicles call when GameSpice Sim is
#    loaded; GSVehicleChassis.native_rig(). Driving overrides stay in script.
# 6: tracked, bike, boat and jet chassis (their arithmetic in GSSimVehicleCraft when GameSpice Sim is loaded),
#    GSVehicleCommand.pitch/roll/yaw/boost/stunt with to_array()/from_array(), turrets in gs_vehicle_mounts.gd.
# 7: core/gs_vehicle_providers.gd (catalogues from addons/*/vehicle_provider.gd); runtime/gs_vehicle_pads.gd (spawn pads);
#    GSVehicleRide.entry_check.
# 8: a stock craft's whole tick is one GSSimVehicleCraft.step (GameSpice Sim 85); craft hold on slopes, a tank steers
#    under braking, a fallen bike and a capsized boat come back up, an empty jet idles; GSVehicleNetSync.SPEED_BITS is 12.
# 9: client/ (GSVehicleCamera, GSVehicleHud, GSVehicleAudio, GSVehicleTextures) and
#    crew/GSVehicleCrew, loaded by path by a host.
# 10: GSVehiclePads.teams_on (no team rule while no sides are in play).
# 11: client/gs_vehicle_animator.gd poses a vehicle's model from def.meta.anim (GSSimVehicleAnim, GameSpice Sim 92, or its
#     script twin); GSVehicleAudio attaches one.
# 12: runtime/gs_vehicle_run_over.gd (who a moving vehicle hit), crew/gs_vehicle_walker.gd (bots walk to a vehicle by the
#    host's nav); GSVehicleInstance.hull(), hull_centre(), distance_to(); GSVehiclePads.revision; GSVehicleCrew.path may
#    answer null for "not this tick".
# 13: GSVehicleAudio.ammo (recoil per gun) and crew; GSVehicleAnimator.crew plays meta.anim.clips.doors; meta.anim.wake.
# 14: run_over and the walker run on gs-sim where it is in (GSSimVehicleRunOver, GSSimVehicleWalker); `native` off
#    for the script.
# 15: GSVehicleAudio plays the whole vehicle (set_ground, set_interior, set_occupants, set_health, observe_ammo,
#     stream_of, played; SFX bus); GSVehicleExplosion.spawn takes a sound.
# 16: the helicopter (runtime/gs_vehicle_heli.gd, GSVehiclePhysics.heli, the "rotor" anim source).
# 17: GSVehicleCamera.kick (the view jumps as a gun fires).
# 18: GSVehiclePads.strays (ridden vehicles whose pad moved or went), found by vehicle_of too.
# 19: crew/gs_vehicle_pilot.gd (GSVehicleCrew's bot pilots look where they fly).
# 20: the spawner's commands, the pads' look and a wreck's clock run on gs-sim where it is in (GSSimVehicleFleet,
#     GSSimVehiclePads, GSSimVehicleWreckClock); GSVehicleBatch.make_fleet.
# 21: the spawner's tick and the pads' look are GameSpice Sim's alone (API 377); a pads script has no _wanted or
#     _step_strays to override.
# 22: GSVehicleCrew.think and GSVehicleCamera.view are GameSpice Sim's alone (API 396); crew/gs_vehicle_pilot.gd is gone.
# 23: needs GameSpice Sim API 409: the animator and GSVehicleDebris have no _process; a GameSpice Sim child node runs them.
# 24: Gone with the move into GameSpice Sim (needs 1129): GSVehicleBatch.is_native, drive, flush and native_drive;
#     GSVehicleBatch.make_fleet takes no spawner. New: wing_area of the craft.
const LEVEL := 24
const OLDEST := 24
