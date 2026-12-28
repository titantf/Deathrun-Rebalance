/*
	Deathrun Rebalance

	Makes titan.tf's Deathrun mode playable with multiplied weapons (TF2x10, TF2x100, TF2x1000).
	The runners (RED) keep their multiplied weapons, but:

	  - Death (the activator, BLU) counts as a fixed health pool, every runner hit is capped at a
	    share of it and the damage Death takes per second is capped too, so no single x1000 hit and
	    no x1000 burst can delete Death at the end of a map.
	  - Runner damage only reaches Death when the runner or the projectile can see Death, so huge
	    splash and long reach can't kill Death behind the walls of the trap booth.
	  - Traps, fall damage and Death's own hits grow with a runner's multiplied health and ignore most
	    multiplied resistance, so a x1000 runner can't tank a trap that kills a normal runner.
	  - Runner self-damage from explosions no longer pushes them (no rocket or sticky jumps over
	    traps), invulnerability (uber, Bonk) is capped at its stock length, shield charges
	    and cloaks are limited per round, and breakable walls and props take stock damage again.
	  - Multiplied mobility attributes (jump height, move speed, charge length, airblast force,
	    melee range...) are clamped back to stock values from configs/deathrun-rebalance.attributes.txt.
	  - Death is kept melee-only and its melee only lands within stock reach.

	All of it switches on only when a multiplier plugin is running (or dr_rebalance_multiplier is
	set), so a vanilla Deathrun map is left alone. Every number is a cvar, see
	cfg/sourcemod/plugin.deathrun-rebalance.cfg and the README.

	Optional: TF2Attributes (attribute clamps) and VS Saxton Hale (Death's health pool).
*/

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>
#tryinclude <titan_build>

#if defined TITAN_BUILD_VERSION
 #define PLUGIN_VERSION TITAN_BUILD_VERSION
#else
 #define PLUGIN_VERSION "1.0.0-dev"
#endif

#define ATTRIBUTE_ROOT "deathrun_rebalance_attributes"
#define NO_LIMIT 999999999.0
#define INVIS_WATCH_SLOT 4
#define DEAD_RINGER 59

// TF2Attributes (FlaminSarge). Declared here instead of including tf2attributes.inc so the
// attribute names can be passed as const strings; the plugin runs without it.
native bool TF2Attrib_SetByName(int entity, const char[] attribute, float value);
native Address TF2Attrib_GetByName(int entity, const char[] attribute);
native float TF2Attrib_GetValue(Address attribute);

// VS Saxton Hale (titan.tf's Deathrun runs saxtonhale_saxton, where Death is Hale).
native bool VSH_IsSaxtonHaleModeEnabled();
native int VSH_GetSaxtonHaleUserId();
native int VSH_GetSaxtonHaleHealthMax();

public Plugin myinfo =
{
	name = "Deathrun Rebalance",
	author = "titan.tf",
	description = "Deathrun balance for multiplied weapons (x10, x100, x1000)",
	version = PLUGIN_VERSION,
	url = "https://github.com/titantf/Deathrun-Rebalance"
};

enum struct AttributeRule
{
	char name[64];
	float min;
	float max;
}

// Conditions that make a runner immune to traps and to Death.
TFCond g_InvulnConds[] =
{
	TFCond_Ubercharged,
	TFCond_UberchargedHidden,
	TFCond_UberchargedCanteen,
	TFCond_UberchargedOnTakeDamage,
	TFCond_Bonked
};

// Map entities whose health decides how long a shortcut or obstacle holds.
char g_WorldDamageClasses[][] =
{
	"func_breakable",
	"func_breakable_surf",
	"func_physbox",
	"func_physbox_multiplayer",
	"prop_physics",
	"prop_physics_multiplayer",
	"prop_physics_override",
	"prop_dynamic",
	"prop_dynamic_override",
	"tf_generic_bomb",
	"tf_pumpkin_bomb"
};

ConVar g_cvEnabled;
ConVar g_cvMultiplier;
ConVar g_cvMinMultiplier;
ConVar g_cvActivatorTeam;
ConVar g_cvDeathHealth;
ConVar g_cvDeathHealthPerRunner;
ConVar g_cvHitCap;
ConVar g_cvDpsCap;
ConVar g_cvRequireSight;
ConVar g_cvMaxRange;
ConVar g_cvDeathKnockback;
ConVar g_cvDeathReach;
ConVar g_cvDeathMeleeOnly;
ConVar g_cvTrapScaling;
ConVar g_cvFallScaling;
ConVar g_cvDeathHitScaling;
ConVar g_cvResistFloor;
ConVar g_cvInvulnCap;
ConVar g_cvBlockBlastJump;
ConVar g_cvShieldCharges;
ConVar g_cvCloaks;
ConVar g_cvWorldDamageScale;
ConVar g_cvAttributes;
ConVar g_cvAttributeFile;

// The multiplier plugins' own switches. SourceMod keeps a cvar after its plugin unloads, and
// titan.tf's unload_gamemodes.cfg sets them to 0, so their values stay meaningful.
ConVar g_cvX1000;
ConVar g_cvX100;
ConVar g_cvX10;

ArrayList g_Rules;

float g_PreDamage[MAXPLAYERS + 1];
bool g_PreDamageSet[MAXPLAYERS + 1];
float g_Budget[MAXPLAYERS + 1];
float g_BudgetTime[MAXPLAYERS + 1];
float g_InvulnSince[MAXPLAYERS + 1];
int g_ShieldCharges[MAXPLAYERS + 1];
int g_Cloaks[MAXPLAYERS + 1];
int g_RunnersAtStart;

// The last runner who hurt Death, and the tick of that hit.
int g_DeathHitBy;
int g_DeathHitTick;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_TF2)
	{
		strcopy(error, err_max, "Deathrun Rebalance is for Team Fortress 2 only.");
		return APLRes_Failure;
	}

	MarkNativeAsOptional("TF2Attrib_SetByName");
	MarkNativeAsOptional("TF2Attrib_GetByName");
	MarkNativeAsOptional("TF2Attrib_GetValue");
	MarkNativeAsOptional("VSH_IsSaxtonHaleModeEnabled");
	MarkNativeAsOptional("VSH_GetSaxtonHaleUserId");
	MarkNativeAsOptional("VSH_GetSaxtonHaleHealthMax");

	RegPluginLibrary("deathrun-rebalance");
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("dr_rebalance_version", PLUGIN_VERSION, "Deathrun Rebalance version.", FCVAR_NOTIFY | FCVAR_DONTRECORD);

	g_cvEnabled = CreateConVar("dr_rebalance_enabled", "1", "1 turns the rebalance on (it still waits for a weapon multiplier, see dr_rebalance_min_multiplier).", _, true, 0.0, true, 1.0);
	g_cvMultiplier = CreateConVar("dr_rebalance_multiplier", "0", "Weapon multiplier in use. 0 reads it from tf2x1000_enabled, tf2x100_enabled and tf2x10_enabled.", _, true, 0.0);
	g_cvMinMultiplier = CreateConVar("dr_rebalance_min_multiplier", "10", "Smallest weapon multiplier the rebalance switches on for. 1 runs it on vanilla weapons too.", _, true, 1.0);
	g_cvActivatorTeam = CreateConVar("dr_rebalance_activator_team", "3", "Death's team: 2 = RED, 3 = BLU. The other team are the runners.", _, true, 2.0, true, 3.0);

	g_cvDeathHealth = CreateConVar("dr_rebalance_death_health", "2048", "Health Death's health bar stands for. Runner damage is scaled so it takes this much stock damage to empty the bar. 0 = no scaling.", _, true, 0.0);
	g_cvDeathHealthPerRunner = CreateConVar("dr_rebalance_death_health_per_runner", "0", "Extra health for every runner alive at round start, added to dr_rebalance_death_health.", _, true, 0.0);
	g_cvHitCap = CreateConVar("dr_rebalance_hit_cap", "0.10", "Most of Death's health bar one runner hit can take (0.10 = 10%, at least 10 hits). 0 = no cap.", _, true, 0.0, true, 1.0);
	g_cvDpsCap = CreateConVar("dr_rebalance_dps_cap", "0.20", "Most of Death's health bar all runners together can take per second (0.20 = 20%, Death lives at least about 4 seconds under fire). 0 = no cap.", _, true, 0.0, true, 1.0);
	g_cvRequireSight = CreateConVar("dr_rebalance_require_sight", "1", "1 = runner damage only reaches Death if the runner or the projectile has a clear line to Death (no damage through walls, glass or grates).", _, true, 0.0, true, 1.0);
	g_cvMaxRange = CreateConVar("dr_rebalance_max_range", "0", "Runner damage to Death from farther than this many units is ignored. 0 = any range.", _, true, 0.0);
	g_cvDeathKnockback = CreateConVar("dr_rebalance_death_knockback", "0", "0 = runner hits don't push Death (multiplied knockback would throw Death out of the trap booth), 1 = stock knockback.", _, true, 0.0, true, 1.0);

	g_cvDeathReach = CreateConVar("dr_rebalance_death_reach", "150", "Death's melee hits only land on runners within this many units (stock reach is about 90 to 125). 0 = no limit.", _, true, 0.0);
	g_cvDeathMeleeOnly = CreateConVar("dr_rebalance_death_melee_only", "1", "1 = Death only keeps its melee weapon.", _, true, 0.0, true, 1.0);

	g_cvTrapScaling = CreateConVar("dr_rebalance_trap_scaling", "1", "1 = trap damage grows with how far a runner's health is above its class's stock health.", _, true, 0.0, true, 1.0);
	g_cvFallScaling = CreateConVar("dr_rebalance_fall_scaling", "1", "1 = fall damage grows the same way.", _, true, 0.0, true, 1.0);
	g_cvDeathHitScaling = CreateConVar("dr_rebalance_death_hit_scaling", "1", "1 = Death's hits on runners grow the same way.", _, true, 0.0, true, 1.0);
	g_cvResistFloor = CreateConVar("dr_rebalance_resist_floor", "0.5", "Damage from traps and Death never drops below this share of its value before resistances (0.5 = resistances cut at most 50%). 0 = resistances apply in full.", _, true, 0.0, true, 1.0);

	g_cvInvulnCap = CreateConVar("dr_rebalance_invuln_cap", "8.0", "Seconds a runner can stay UberCharged or Bonked before it is removed (stock uber and Bonk last 8). 0 = no cap.", _, true, 0.0);
	g_cvBlockBlastJump = CreateConVar("dr_rebalance_block_blast_jump", "1", "1 = a runner's own explosions don't push them (no rocket, sticky or detonator jumps).", _, true, 0.0, true, 1.0);
	g_cvShieldCharges = CreateConVar("dr_rebalance_shield_charges", "2", "Demoman shield charges a runner gets per round. 0 = unlimited.", _, true, 0.0);
	g_cvCloaks = CreateConVar("dr_rebalance_cloaks", "1", "Times a runner Spy can cloak per round. The Dead Ringer is not counted. 0 = unlimited.", _, true, 0.0);
	g_cvWorldDamageScale = CreateConVar("dr_rebalance_world_damage_scale", "0", "Runner damage to breakable walls, glass and props is multiplied by this. 0 = 1 / weapon multiplier (stock damage), 1 = unchanged.", _, true, 0.0);

	g_cvAttributes = CreateConVar("dr_rebalance_attributes", "1", "1 = clamp runner weapon attributes with the attribute file (needs TF2Attributes).", _, true, 0.0, true, 1.0);
	g_cvAttributeFile = CreateConVar("dr_rebalance_attribute_file", "configs/deathrun-rebalance.attributes.txt", "Attribute clamp file, relative to addons/sourcemod.");

	AutoExecConfig(true, "plugin.deathrun-rebalance");

	g_Rules = new ArrayList(sizeof(AttributeRule));

	HookEvent("post_inventory_application", Event_Inventory);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_ArenaRoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Pre);

	RegConsoleCmd("sm_drrebalance", Command_Status, "Shows whether the Deathrun rebalance is on and Death's damage limits.");
	RegAdminCmd("sm_drrebalance_reload", Command_Reload, ADMFLAG_CONFIG, "Reloads the Deathrun Rebalance attribute file.");

	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client))
		{
			OnClientPutInServer(client);
		}
	}
	HookWorldEntities();
}

public void OnConfigsExecuted()
{
	FindMultiplierConVars();
	LoadAttributeRules();
}

public void OnMapStart()
{
	g_RunnersAtStart = 0;
	CreateTimer(0.25, Timer_Invuln, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnClientPutInServer(int client)
{
	ResetClient(client);
	SDKHook(client, SDKHook_OnTakeDamage, Hook_PlayerDamage);
	SDKHook(client, SDKHook_OnTakeDamageAlive, Hook_PlayerDamageAlive);
}

public void OnClientDisconnect(int client)
{
	ResetClient(client);
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (IsWorldDamageClass(classname))
	{
		SDKHook(entity, SDKHook_OnTakeDamage, Hook_WorldDamage);
	}
}

/* ---------------------------------------------------------------------------------------------
	State
--------------------------------------------------------------------------------------------- */

void ResetClient(int client)
{
	g_PreDamage[client] = 0.0;
	g_PreDamageSet[client] = false;
	g_Budget[client] = -1.0;
	g_BudgetTime[client] = 0.0;
	g_InvulnSince[client] = 0.0;
	g_ShieldCharges[client] = 0;
	g_Cloaks[client] = 0;
}

void FindMultiplierConVars()
{
	if (g_cvX1000 == null)
	{
		g_cvX1000 = FindConVar("tf2x1000_enabled");
	}
	if (g_cvX100 == null)
	{
		g_cvX100 = FindConVar("tf2x100_enabled");
	}
	if (g_cvX10 == null)
	{
		g_cvX10 = FindConVar("tf2x10_enabled");
	}
}

int GetMultiplier()
{
	int forced = g_cvMultiplier.IntValue;
	if (forced > 0)
	{
		return forced;
	}
	if (g_cvX1000 != null && g_cvX1000.BoolValue)
	{
		return 1000;
	}
	if (g_cvX100 != null && g_cvX100.BoolValue)
	{
		return 100;
	}
	if (g_cvX10 != null && g_cvX10.BoolValue)
	{
		return 10;
	}
	return 1;
}

bool IsActive()
{
	return g_cvEnabled.BoolValue && GetMultiplier() >= g_cvMinMultiplier.IntValue;
}

int ActivatorTeam()
{
	return g_cvActivatorTeam.IntValue == 2 ? 2 : 3;
}

int RunnerTeam()
{
	return ActivatorTeam() == 2 ? 3 : 2;
}

bool IsClientIndex(int client)
{
	return client >= 1 && client <= MaxClients && IsClientInGame(client);
}

int CountAliveRunners()
{
	int team = RunnerTeam();
	int count;
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client) && IsPlayerAlive(client) && GetClientTeam(client) == team)
		{
			count++;
		}
	}
	return count;
}

bool AttributesAvailable()
{
	return GetFeatureStatus(FeatureType_Native, "TF2Attrib_GetByName") == FeatureStatus_Available;
}

bool HaleAvailable()
{
	return GetFeatureStatus(FeatureType_Native, "VSH_GetSaxtonHaleUserId") == FeatureStatus_Available;
}

/* ---------------------------------------------------------------------------------------------
	Events
--------------------------------------------------------------------------------------------- */

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	FindMultiplierConVars();
	g_RunnersAtStart = 0;
	for (int client = 1; client <= MaxClients; client++)
	{
		ResetClient(client);
	}
}

public void Event_ArenaRoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_RunnersAtStart = CountAliveRunners();
	for (int client = 1; client <= MaxClients; client++)
	{
		g_Budget[client] = -1.0;
	}
	// VS Saxton Hale turns Death into Hale just after the round starts; give it time.
	CreateTimer(0.5, Timer_RoundRules, _, TIMER_FLAG_NO_MAPCHANGE);
}

// titan.tf's VS Saxton Hale for Deathrun names Death as the killer of everybody, so that traps score for
// Death. When a runner kills Death it does so too: Death "killed" itself and the runner got nothing.
// This plugin loads after it, so this hook runs after its hook and gives the kill back.
public Action Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int victim = GetClientOfUserId(userid);
	if (victim < 1 || event.GetInt("attacker") != userid || GetClientTeam(victim) != ActivatorTeam())
	{
		return Plugin_Continue;
	}
	int killer = GetClientOfUserId(g_DeathHitBy);
	if (killer < 1 || killer == victim || g_DeathHitTick != GetGameTickCount())
	{
		return Plugin_Continue; // Death's own fault: a fall, a trap or suicide
	}
	event.SetInt("attacker", g_DeathHitBy);
	return Plugin_Changed;
}

public void Event_Inventory(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client > 0)
	{
		g_InvulnSince[client] = 0.0;
		g_Budget[client] = -1.0;
	}
	// The multiplier plugins set their attributes when the loadout is given (titan.tf's
	// tf2x1000 at post_inventory_application, stock TF2x10 within 0.3 s), so clamp after them.
	CreateTimer(0.5, Timer_AfterInventory, userid, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_AfterInventory(Handle timer, any userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsPlayerAlive(client) && IsActive())
	{
		ApplyLoadoutRules(client);
	}
	return Plugin_Stop;
}

public Action Timer_RoundRules(Handle timer)
{
	if (!IsActive())
	{
		return Plugin_Stop;
	}
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client) && IsPlayerAlive(client))
		{
			ApplyLoadoutRules(client);
		}
	}
	return Plugin_Stop;
}

void ApplyLoadoutRules(int client)
{
	int team = GetClientTeam(client);
	if (team == ActivatorTeam())
	{
		if (g_cvDeathMeleeOnly.BoolValue)
		{
			StripToMelee(client);
		}
	}
	else if (team == RunnerTeam())
	{
		if (g_cvAttributes.BoolValue)
		{
			ClampAttributes(client);
		}
	}
}

void StripToMelee(int client)
{
	int melee = GetPlayerWeaponSlot(client, TFWeaponSlot_Melee);
	if (melee == -1)
	{
		return; // Never leave Death with nothing.
	}
	for (int slot = 0; slot <= 5; slot++)
	{
		if (slot != TFWeaponSlot_Melee)
		{
			TF2_RemoveWeaponSlot(client, slot);
		}
	}
	SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", melee);
}

/* ---------------------------------------------------------------------------------------------
	Damage
--------------------------------------------------------------------------------------------- */

public Action Hook_PlayerDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	g_PreDamageSet[victim] = false;
	if (!IsActive())
	{
		return Plugin_Continue;
	}

	int victimTeam = GetClientTeam(victim);

	// A runner's own explosion: keep the damage, drop the push.
	if (attacker == victim)
	{
		if (victimTeam == RunnerTeam() && g_cvBlockBlastJump.BoolValue && (damagetype & DMG_BLAST))
		{
			damagetype |= DMG_PREVENT_PHYSICS_FORCE;
			return Plugin_Changed;
		}
		return Plugin_Continue;
	}

	bool attackerIsClient = IsClientIndex(attacker);

	// A runner hitting Death.
	if (victimTeam == ActivatorTeam())
	{
		if (!attackerIsClient || GetClientTeam(attacker) != RunnerTeam())
		{
			return Plugin_Continue;
		}
		if (g_cvRequireSight.BoolValue && !CanReach(attacker, inflictor, victim))
		{
			return Plugin_Handled;
		}
		float range = g_cvMaxRange.FloatValue;
		if (range > 0.0)
		{
			float eye[3], center[3];
			GetClientEyePosition(attacker, eye);
			GetClientCenter(victim, center);
			if (GetVectorDistance(eye, center) > range)
			{
				return Plugin_Handled;
			}
		}
		if (!g_cvDeathKnockback.BoolValue)
		{
			damagetype |= DMG_PREVENT_PHYSICS_FORCE;
			return Plugin_Changed;
		}
		return Plugin_Continue;
	}

	// Death or a trap hitting a runner.
	if (victimTeam == RunnerTeam())
	{
		bool fromDeath = attackerIsClient && GetClientTeam(attacker) == ActivatorTeam();
		if (!fromDeath && attackerIsClient)
		{
			return Plugin_Continue; // another runner (friendly fire at round end)
		}
		if (fromDeath)
		{
			float reach = g_cvDeathReach.FloatValue;
			if (reach > 0.0 && inflictor == attacker && weapon > MaxClients && weapon == GetPlayerWeaponSlot(attacker, TFWeaponSlot_Melee))
			{
				float eye[3], center[3];
				GetClientEyePosition(attacker, eye);
				GetClientCenter(victim, center);
				if (GetVectorDistance(eye, center) > reach)
				{
					return Plugin_Handled;
				}
			}
		}
		g_PreDamage[victim] = damage;
		g_PreDamageSet[victim] = true;
	}
	return Plugin_Continue;
}

public Action Hook_PlayerDamageAlive(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	bool preSet = g_PreDamageSet[victim];
	g_PreDamageSet[victim] = false;

	int victimTeam = GetClientTeam(victim);
	if (victimTeam == ActivatorTeam() && attacker != victim && IsClientIndex(attacker))
	{
		g_DeathHitBy = GetClientUserId(attacker);
		g_DeathHitTick = GetGameTickCount();
	}
	if (!IsActive())
	{
		return Plugin_Continue;
	}

	if (victimTeam == ActivatorTeam())
	{
		if (attacker == victim || !IsClientIndex(attacker) || GetClientTeam(attacker) != RunnerTeam())
		{
			return Plugin_Continue;
		}
		float limited = LimitDeathDamage(victim, damage);
		if (limited != damage)
		{
			damage = limited;
			return Plugin_Changed;
		}
		return Plugin_Continue;
	}

	if (victimTeam != RunnerTeam() || !preSet)
	{
		return Plugin_Continue;
	}

	float result = damage;
	float floorShare = g_cvResistFloor.FloatValue;
	if (floorShare > 0.0 && result < g_PreDamage[victim] * floorShare)
	{
		result = g_PreDamage[victim] * floorShare;
	}

	bool scale;
	if (IsClientIndex(attacker))
	{
		scale = g_cvDeathHitScaling.BoolValue;
	}
	else if (damagetype & DMG_FALL)
	{
		scale = g_cvFallScaling.BoolValue;
	}
	else
	{
		scale = g_cvTrapScaling.BoolValue;
	}
	if (scale)
	{
		result *= RunnerHealthRatio(victim);
	}

	if (result != damage)
	{
		damage = result;
		return Plugin_Changed;
	}
	return Plugin_Continue;
}

public Action Hook_WorldDamage(int entity, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (!IsActive() || !IsClientIndex(attacker) || GetClientTeam(attacker) != RunnerTeam())
	{
		return Plugin_Continue;
	}
	float scale = WorldDamageScale();
	if (scale == 1.0)
	{
		return Plugin_Continue;
	}
	damage *= scale;
	return Plugin_Changed;
}

float WorldDamageScale()
{
	float scale = g_cvWorldDamageScale.FloatValue;
	if (scale > 0.0)
	{
		return scale;
	}
	int multiplier = GetMultiplier();
	return multiplier > 1 ? 1.0 / float(multiplier) : 1.0;
}

// Death's health in the units the caps are measured in: the real health bar.
float DeathMaxHealth(int client)
{
	if (HaleAvailable() && VSH_IsSaxtonHaleModeEnabled() && VSH_GetSaxtonHaleUserId() == GetClientUserId(client))
	{
		// VS Saxton Hale keeps Hale's health itself and rewrites it every 0.2 s.
		int haleMax = VSH_GetSaxtonHaleHealthMax();
		if (haleMax > 0)
		{
			return float(haleMax);
		}
	}
	return float(GetMaxHealthOf(client));
}

float DeathCountedHealth()
{
	float health = g_cvDeathHealth.FloatValue;
	if (health <= 0.0)
	{
		return 0.0;
	}
	int runners = g_RunnersAtStart > 0 ? g_RunnersAtStart : CountAliveRunners();
	return health + g_cvDeathHealthPerRunner.FloatValue * float(runners);
}

float LimitDeathDamage(int victim, float damage)
{
	float maxHealth = DeathMaxHealth(victim);
	if (maxHealth <= 0.0)
	{
		return damage;
	}

	// The bar stands for dr_rebalance_death_health, whatever its real size.
	float result = damage;
	float counted = DeathCountedHealth();
	if (counted > 0.0)
	{
		result *= maxHealth / counted;
	}

	float hitCap = g_cvHitCap.FloatValue;
	if (hitCap > 0.0 && result > maxHealth * hitCap)
	{
		result = maxHealth * hitCap;
	}

	// Damage budget that refills at dr_rebalance_dps_cap of the bar per second and holds at
	// most one second's worth.
	float dpsCap = g_cvDpsCap.FloatValue;
	if (dpsCap > 0.0)
	{
		float now = GetGameTime();
		float perSecond = maxHealth * dpsCap;
		float budget;
		if (g_Budget[victim] < 0.0 || g_BudgetTime[victim] <= 0.0)
		{
			budget = perSecond;
		}
		else
		{
			budget = g_Budget[victim] + (now - g_BudgetTime[victim]) * perSecond;
			if (budget > perSecond)
			{
				budget = perSecond;
			}
		}
		if (result > budget)
		{
			result = budget;
		}
		g_Budget[victim] = budget - result;
		g_BudgetTime[victim] = now;
	}
	return result;
}

// How far a runner's health is above its class's stock health. Stock overheal (up to 1.5x) does
// not count, multiplied overheal does.
float RunnerHealthRatio(int client)
{
	float base = ClassBaseHealth(TF2_GetPlayerClass(client));
	float maxHealth = float(GetMaxHealthOf(client));
	float overheal = float(GetClientHealth(client)) / 1.5;
	float health = maxHealth > overheal ? maxHealth : overheal;
	float ratio = health / base;
	return ratio > 1.0 ? ratio : 1.0;
}

float ClassBaseHealth(TFClassType playerClass)
{
	switch (playerClass)
	{
		case TFClass_Soldier:
		{
			return 200.0;
		}
		case TFClass_Pyro, TFClass_DemoMan:
		{
			return 175.0;
		}
		case TFClass_Heavy:
		{
			return 300.0;
		}
		case TFClass_Medic:
		{
			return 150.0;
		}
	}
	return 125.0; // Scout, Engineer, Sniper, Spy
}

int GetMaxHealthOf(int client)
{
	int resource = GetPlayerResourceEntity();
	if (resource != -1)
	{
		int health = GetEntProp(resource, Prop_Send, "m_iMaxHealth", _, client);
		if (health > 0)
		{
			return health;
		}
	}
	return GetEntProp(client, Prop_Data, "m_iMaxHealth");
}

void GetClientCenter(int client, float center[3])
{
	GetClientAbsOrigin(client, center);
	float maxs[3];
	GetEntPropVector(client, Prop_Send, "m_vecMaxs", maxs);
	center[2] += maxs[2] * 0.5;
}

// True if the attacker's eyes or the projectile have a clear line (world and brush entities,
// including glass and grates) to Death's eyes or body.
bool CanReach(int attacker, int inflictor, int victim)
{
	float targets[2][3];
	GetClientEyePosition(victim, targets[0]);
	GetClientCenter(victim, targets[1]);

	float sources[2][3];
	int sourceCount = 1;
	GetClientEyePosition(attacker, sources[0]);
	if (inflictor > MaxClients && IsValidEntity(inflictor) && HasEntProp(inflictor, Prop_Data, "m_vecAbsOrigin"))
	{
		GetEntPropVector(inflictor, Prop_Data, "m_vecAbsOrigin", sources[1]);
		if (HasEntProp(inflictor, Prop_Send, "m_vecMaxs"))
		{
			float maxs[3];
			GetEntPropVector(inflictor, Prop_Send, "m_vecMaxs", maxs);
			sources[1][2] += maxs[2] * 0.5; // a sentry's barrel, not its feet
		}
		sourceCount = 2;
	}

	for (int s = 0; s < sourceCount; s++)
	{
		for (int t = 0; t < 2; t++)
		{
			TR_TraceRay(sources[s], targets[t], MASK_SOLID_BRUSHONLY, RayType_EndPoint);
			if (!TR_DidHit())
			{
				return true;
			}
		}
	}
	return false;
}

bool IsWorldDamageClass(const char[] classname)
{
	for (int i = 0; i < sizeof(g_WorldDamageClasses); i++)
	{
		if (StrEqual(classname, g_WorldDamageClasses[i]))
		{
			return true;
		}
	}
	return false;
}

void HookWorldEntities()
{
	char classname[64];
	int count = GetMaxEntities();
	for (int entity = MaxClients + 1; entity < count; entity++)
	{
		if (IsValidEntity(entity) && GetEntityClassname(entity, classname, sizeof(classname)) && IsWorldDamageClass(classname))
		{
			SDKHook(entity, SDKHook_OnTakeDamage, Hook_WorldDamage);
		}
	}
}

/* ---------------------------------------------------------------------------------------------
	Invulnerability, shield charges and cloaks
--------------------------------------------------------------------------------------------- */

public Action Timer_Invuln(Handle timer)
{
	FindMultiplierConVars();
	float cap = g_cvInvulnCap.FloatValue;
	bool active = cap > 0.0 && IsActive();
	float now = GetGameTime();
	int team = RunnerTeam();

	for (int client = 1; client <= MaxClients; client++)
	{
		if (!active || !IsClientInGame(client) || !IsPlayerAlive(client) || GetClientTeam(client) != team || !HasInvuln(client))
		{
			g_InvulnSince[client] = 0.0;
			continue;
		}
		if (g_InvulnSince[client] <= 0.0)
		{
			g_InvulnSince[client] = now;
		}
		else if (now - g_InvulnSince[client] >= cap)
		{
			// Keep g_InvulnSince set: a Medi Gun that re-applies uber is stripped again next tick.
			RemoveInvuln(client);
		}
	}
	return Plugin_Continue;
}

bool HasInvuln(int client)
{
	for (int i = 0; i < sizeof(g_InvulnConds); i++)
	{
		if (TF2_IsPlayerInCondition(client, g_InvulnConds[i]))
		{
			return true;
		}
	}
	return false;
}

void RemoveInvuln(int client)
{
	for (int i = 0; i < sizeof(g_InvulnConds); i++)
	{
		if (TF2_IsPlayerInCondition(client, g_InvulnConds[i]))
		{
			TF2_RemoveCondition(client, g_InvulnConds[i]);
		}
	}

	// End the charge of any Medi Gun still UberCharging this runner (or the Medic himself).
	char classname[32];
	for (int medic = 1; medic <= MaxClients; medic++)
	{
		if (!IsClientInGame(medic) || !IsPlayerAlive(medic) || TF2_GetPlayerClass(medic) != TFClass_Medic)
		{
			continue;
		}
		int medigun = GetPlayerWeaponSlot(medic, TFWeaponSlot_Secondary);
		if (medigun == -1 || !GetEntityClassname(medigun, classname, sizeof(classname)) || !StrEqual(classname, "tf_weapon_medigun"))
		{
			continue;
		}
		if (!GetEntProp(medigun, Prop_Send, "m_bChargeRelease"))
		{
			continue;
		}
		if (medic == client || GetEntPropEnt(medigun, Prop_Send, "m_hHealingTarget") == client)
		{
			SetEntPropFloat(medigun, Prop_Send, "m_flChargeLevel", 0.0);
		}
	}
}

public void TF2_OnConditionAdded(int client, TFCond condition)
{
	if ((condition != TFCond_Charging && condition != TFCond_Cloaked) || !IsClientIndex(client) || GetClientTeam(client) != RunnerTeam())
	{
		return;
	}
	if (condition == TFCond_Cloaked)
	{
		CountCloak(client);
		return;
	}
	int limit = g_cvShieldCharges.IntValue;
	if (limit <= 0 || !IsActive())
	{
		return;
	}
	g_ShieldCharges[client]++;
	if (g_ShieldCharges[client] > limit)
	{
		RequestFrame(Frame_StopCharge, GetClientUserId(client));
	}
}

public void Frame_StopCharge(any userid)
{
	int client = GetClientOfUserId(userid);
	if (client == 0 || !IsPlayerAlive(client))
	{
		return;
	}
	TF2_RemoveCondition(client, TFCond_Charging);
	SetEntPropFloat(client, Prop_Send, "m_flChargeMeter", 0.0);
	PrintCenterText(client, "Shield charges are limited to %d per round.", g_cvShieldCharges.IntValue);
}

// titan.tf's Deathrun plugin tells a Spy "Cloaks Left: 1" at round start, but it only counts while the
// round state is "running", which an arena round never is, so nothing held Spies to it.
void CountCloak(int client)
{
	int limit = g_cvCloaks.IntValue;
	if (limit <= 0 || !IsActive() || HasDeadRinger(client))
	{
		return;
	}
	g_Cloaks[client]++;
	if (g_Cloaks[client] > limit)
	{
		RequestFrame(Frame_StopCloak, GetClientUserId(client));
	}
}

bool HasDeadRinger(int client)
{
	int watch = GetPlayerWeaponSlot(client, INVIS_WATCH_SLOT);
	return watch != -1 && GetEntProp(watch, Prop_Send, "m_iItemDefinitionIndex") == DEAD_RINGER;
}

public void Frame_StopCloak(any userid)
{
	int client = GetClientOfUserId(userid);
	if (client == 0 || !IsPlayerAlive(client))
	{
		return;
	}
	TF2_RemoveCondition(client, TFCond_Cloaked);
	SetEntPropFloat(client, Prop_Send, "m_flCloakMeter", 0.0);
	PrintCenterText(client, "Cloaks are limited to %d per round.", g_cvCloaks.IntValue);
}

/* ---------------------------------------------------------------------------------------------
	Attribute clamps
--------------------------------------------------------------------------------------------- */

void LoadAttributeRules()
{
	g_Rules.Clear();

	char relative[PLATFORM_MAX_PATH], path[PLATFORM_MAX_PATH];
	g_cvAttributeFile.GetString(relative, sizeof(relative));
	BuildPath(Path_SM, path, sizeof(path), "%s", relative);
	if (!FileExists(path))
	{
		LogError("Attribute file %s is missing; attribute clamps are off.", path);
		return;
	}

	KeyValues kv = new KeyValues(ATTRIBUTE_ROOT);
	if (!kv.ImportFromFile(path))
	{
		LogError("Attribute file %s does not parse; attribute clamps are off.", path);
		delete kv;
		return;
	}

	char root[64];
	kv.GetSectionName(root, sizeof(root));
	if (!StrEqual(root, ATTRIBUTE_ROOT))
	{
		LogError("Attribute file %s starts with \"%s\", expected \"%s\"; attribute clamps are off.", path, root, ATTRIBUTE_ROOT);
		delete kv;
		return;
	}

	if (kv.GotoFirstSubKey())
	{
		do
		{
			AttributeRule rule;
			kv.GetSectionName(rule.name, sizeof(rule.name));
			rule.min = kv.GetFloat("min", -NO_LIMIT);
			rule.max = kv.GetFloat("max", NO_LIMIT);
			if (rule.min > rule.max)
			{
				LogError("Attribute file %s: \"%s\" has min above max; skipped.", path, rule.name);
				continue;
			}
			g_Rules.PushArray(rule);
		}
		while (kv.GotoNextKey());
	}
	delete kv;
}

void ClampAttributes(int client)
{
	if (g_Rules.Length == 0 || !AttributesAvailable())
	{
		return;
	}

	int changed = ClampEntity(client);
	for (int slot = 0; slot <= 5; slot++)
	{
		int weapon = GetPlayerWeaponSlot(client, slot);
		if (weapon > MaxClients)
		{
			changed += ClampEntity(weapon);
		}
	}
	int wearable = -1;
	while ((wearable = FindEntityByClassname(wearable, "tf_wearable*")) != -1)
	{
		if (GetEntPropEnt(wearable, Prop_Send, "m_hOwnerEntity") == client)
		{
			changed += ClampEntity(wearable);
		}
	}

	if (changed > 0)
	{
		// Makes the game recalculate the runner's speed.
		TF2_AddCondition(client, TFCond_SpeedBuffAlly, 0.01);
	}
}

int ClampEntity(int entity)
{
	int changed;
	AttributeRule rule;
	for (int i = 0; i < g_Rules.Length; i++)
	{
		g_Rules.GetArray(i, rule);
		Address attribute = TF2Attrib_GetByName(entity, rule.name);
		if (attribute == Address_Null)
		{
			continue;
		}
		float value = TF2Attrib_GetValue(attribute);
		float clamped = value;
		if (clamped < rule.min)
		{
			clamped = rule.min;
		}
		if (clamped > rule.max)
		{
			clamped = rule.max;
		}
		if (clamped != value)
		{
			TF2Attrib_SetByName(entity, rule.name, clamped);
			changed++;
		}
	}
	return changed;
}

/* ---------------------------------------------------------------------------------------------
	Commands
--------------------------------------------------------------------------------------------- */

public Action Command_Status(int client, int args)
{
	FindMultiplierConVars();
	ReplyToCommand(client, "[Deathrun Rebalance] %s: weapon multiplier x%d (switches on from x%d), %d attribute clamps%s.",
		IsActive() ? "on" : "off", GetMultiplier(), g_cvMinMultiplier.IntValue, g_Rules.Length,
		AttributesAvailable() ? "" : " (TF2Attributes not loaded, clamps unused)");

	int team = ActivatorTeam();
	for (int death = 1; death <= MaxClients; death++)
	{
		if (!IsClientInGame(death) || !IsPlayerAlive(death) || GetClientTeam(death) != team)
		{
			continue;
		}
		float maxHealth = DeathMaxHealth(death);
		float counted = DeathCountedHealth();
		ReplyToCommand(client, "[Deathrun Rebalance] Death %N: %.0f health bar counted as %.0f, at most %.0f per hit and %.0f per second.",
			death, maxHealth, counted > 0.0 ? counted : maxHealth,
			maxHealth * g_cvHitCap.FloatValue, maxHealth * g_cvDpsCap.FloatValue);
	}
	return Plugin_Handled;
}

public Action Command_Reload(int client, int args)
{
	LoadAttributeRules();
	int clamped;
	if (IsActive() && g_cvAttributes.BoolValue)
	{
		int team = RunnerTeam();
		for (int runner = 1; runner <= MaxClients; runner++)
		{
			if (IsClientInGame(runner) && IsPlayerAlive(runner) && GetClientTeam(runner) == team)
			{
				ClampAttributes(runner);
				clamped++;
			}
		}
	}
	ReplyToCommand(client, "[Deathrun Rebalance] Loaded %d attribute clamps, applied to %d runners.", g_Rules.Length, clamped);
	return Plugin_Handled;
}
