# Zenith plugin - starts a Zenith battle (Classique 1v1 or Double 2v2, see 003 Format.rb) against a
# generated, named opponent.
# API verified against the real PSDK API (Battle::Logic::BattleInfo, PFM::Bag,
# $scene.call_scene, $game_temp.battle_can_lose, $options.battle_mode, Yuki::Sw::BT_Victory/
# BT_Defeat) using the official PSDK doc "Create Trainer With Script.md" and the engine source
# itself, bundled with the local Pokemon Studio install - see md/ARCHITECTURE.md.
module Zenith
  module BattleLauncher
    class << self
      # Tier of the battle currently running, read by Zenith::BattleEndZPAnnounce (below) since
      # Battle::Scene#battle_end has no way to receive it as a normal argument.
      attr_accessor :current_tier
    end

    module_function

    # Start a single Zenith battle of the run's format (Zenith::Format.current_key) against a generated
    # opponent at the given tier. Same rules in every format: one trainer with 6 Pokemon, of which
    # Zenith::Format.vs_type fight at once on each side.
    # @param tier [Integer] current streak tier (1-based)
    # @param trainer [Hash] one entry of Zenith::Content.trainers (name/tag/battler/charset)
    # @return [Symbol] :victory, :defeat, :flee or :wild_flee (see Yuki::Sw::BT_* switches)
    def start_battle(tier, trainer)
      config = Configs.zenith
      self.current_tier = tier

      vs_type = Zenith::Format.vs_type
      # couple/triplet = ONE enemy trainer sending several Pokemon (trainer sprite centered, plural
      # "sent out" text) - see Battle::Visual trainer_sending_pokemon_start; not two trainers.
      battle_info = Battle::Logic::BattleInfo.new(
        max_level: Zenith::Format.level_cap, vs_type: vs_type, couple: vs_type == 2, triplet: vs_type == 3
      )
      battle_info.add_party(0, *battle_info.player_basic_info)

      party = Zenith::OpponentGenerator.generate_party(tier)
      bag = PFM::Bag.new # no items for now, see ZENITH.md open questions (ZP shop catalog)

      battle_info.add_party(
        1, party,
        trainer[:name],
        'Participant',      # trainer class
        trainer[:battler],
        bag,
        0, # base_money: 0 on purpose, Zenith pays in ZP, not regular trainer money
        config.ai_tier(tier)
      )

      # A real Zenith defeat must NOT trigger the vanilla "blacked out, lost money, warped to the
      # last Pokemon Center" sequence (that only happens when battle_can_lose is false, which is
      # the *default* - confirmed by a real in-game test, see CHANGELOG.md).
      previous_can_lose = $game_temp.battle_can_lose
      # No free switch offered to the player when the opponent's Pokemon faints ("Set" battle
      # style, like a tournament) - $options.battle_mode is the player's own Battle Style
      # preference (true = Shift/offers a free switch), temporarily overridden then restored.
      previous_battle_mode = $options.battle_mode

      $game_temp.battle_can_lose = true
      $options.battle_mode = false
      $game_switches[Zenith::IN_BATTLE_SWITCH] = true

      $scene.call_scene(Battle::Scene, battle_info)

      $game_switches[Zenith::IN_BATTLE_SWITCH] = false
      $options.battle_mode = previous_battle_mode
      $game_temp.battle_can_lose = previous_can_lose

      return :victory if $game_switches[Yuki::Sw::BT_Victory]
      return :defeat if $game_switches[Yuki::Sw::BT_Defeat]
      return :flee if $game_switches[Yuki::Sw::BT_Player_Flee]

      return :wild_flee
    end
  end

  # Shows "+X ZP (total : Y ZP) - Serie : N victoire(s)" INSIDE the battle scene, right before it
  # closes (user request 2026-09-23: see the ZP reward AND the win streak before the battle
  # screen fades back to the map) - not from ArenaSequence#after_battle, which only runs once
  # control is already back on the map, several steps later.
  #
  # This works here specifically because we're prepending `Battle::Scene#battle_end` itself: at
  # this point `self` IS the (still valid, still on-screen) battle scene, and
  # `return_to_last_scene` - the method that swaps `$scene` to a fresh, not-yet-initialized
  # Scene_Map (see ArenaSequence.rb's own header comment for that whole saga) - has NOT run yet,
  # since it's the very last thing `battle_end` does and we run BEFORE calling super. Calling
  # `display_message_and_wait` anywhere else, after the battle, hits that exact crash again.
  module BattleEndZPAnnounce
    def battle_end
      if $game_switches[Zenith::IN_BATTLE_SWITCH] && @logic.battle_result == 0 # 0 = victory
        tier = Zenith::BattleLauncher.current_tier || 1
        reward = Configs.zenith.zp_reward(tier)
        total = $game_variables[479] + reward # zenith_zp - not yet updated, after_battle does that later
        plural = tier > 1 ? 's' : ''
        # "tier" IS the streak here: winning the battle fought at palier N means N wins in a row
        # so far (after_battle bumps zenith_classique_palier to N+1 for the NEXT fight, later).
        display_message_and_wait("+#{reward} ZP (total : #{total} ZP) - Serie : #{tier} victoire#{plural}")
      end

      return super
    end
  end
end

Battle::Scene.prepend(Zenith::BattleEndZPAnnounce)
