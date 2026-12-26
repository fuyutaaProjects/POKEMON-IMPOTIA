# Zenith plugin - disables the bag ("SAC") command during a Zenith battle.
#
# The other two requested restrictions turned out to already be handled by the vanilla PSDK
# battle engine once BattleLauncher's BattleInfo is set up the way it already is - verified in
# the real engine source (scripts/5_Battle_04_Logic.rb of the local PSDK install):
# - No XP gained: `Battle::Logic::BattleInfo#disallow_exp?` returns true whenever `max_level` is
#   set (`return @max_level || $game_switches[Yuki::Sw::BT_NoExp]`) - already the case since
#   BattleLauncher always passes `max_level: Zenith::Format.level_cap`.
# - No money won/lost: money won is `base_moneys[1].sum * last_pokemon.level`, and
#   BattleLauncher already passes `base_money: 0` - so 0 is won. Money lost on defeat only
#   happens through `player_loose_sequence`, which only runs when `$game_temp.battle_can_lose`
#   is false (early-game "can't really lose" tutorial fights) - Zenith battles never touch that
#   flag, so it stays at its default (true), and a real Zenith defeat never triggers that
#   money-loss/blackout sequence.
#
# The bag has no equivalent built-in flag, so this patches `BattleUI::PlayerChoiceAbstraction#
# choice_bag` (the method the "SAC" button ultimately calls) to refuse the input while a Zenith
# battle switch is active.
#
# IMPORTANT (bug found & fixed 2026-09-23, wrong failure message): `choice_bag` returning false
# is not enough on its own. `BattleUI::PlayerChoice#validate` (5_Battle_01_Scene.rb) does
# `return show_flee_choice_failure unless success` for EVERY button (attack/bag/pokemon/flee
# alike) - `show_flee_choice_failure` is hardcoded to ask the FLEE handler for its refusal reason
# and display THAT text, regardless of which button was actually pressed. So refusing the bag via
# `choice_bag` alone showed the flee handler's "Fuite impossible" message, which is wrong/
# confusing here - the player isn't trying to flee. Fixed by also overriding `validate` itself to
# intercept the bag button specifically and show our own message instead of falling through to
# the generic (flee-flavored) failure path.
module Zenith
  # Switch turned ON by BattleLauncher for the duration of a Zenith battle, OFF right after.
  # Purely internal (like switches 480/481) - no need to name it in RPG Maker's database.
  IN_BATTLE_SWITCH = 482

  module BagRestriction
    def choice_bag
      return false if $game_switches[Zenith::IN_BATTLE_SWITCH]

      return super
    end
  end

  # Overrides BattleUI::PlayerChoice#validate (not #choice_bag - see file header) so the bag
  # button shows a Zenith-specific message instead of the engine's generic flee-failure text.
  module PlayerChoiceBagMessage
    BAG_DISABLED_MESSAGE = 'Le sac est desactive pendant un combat du Zenith !'

    def validate
      if @index == 1 && $game_switches[Zenith::IN_BATTLE_SWITCH]
        bounce_button
        return show_zenith_bag_choice_failure
      end

      return super
    end

    private

    # Mirrors show_flee_choice_failure's own structure (buzzer + hide/show animation + message
    # window) but with our own text instead of asking the flee handler for its reason.
    def show_zenith_bag_choice_failure
      play_buzzer_se
      hide
      scene.visual.animations << animation_handler[:hide_show]
      scene.visual.wait_for_animation
      scene.message_window.with_attributes(wait_input: true) do
        scene.display_message_and_wait(BAG_DISABLED_MESSAGE)
      end
      show
    end
  end
end

BattleUI::PlayerChoiceAbstraction.prepend(Zenith::BagRestriction)
BattleUI::PlayerChoice.prepend(Zenith::PlayerChoiceBagMessage)

# No EV gain from beating Zenith opponents, in every format (user request 2026-09-23). Already the
# case through `battle_info.max_level` (ExpHandler#distribute_exp_for returns before
# distribute_ev_to when BattleInfo#disallow_exp?), this makes it explicit and independent of that
# side effect - including Power items (distribute_ev_bonus_to is called from distribute_ev_to).
module Zenith
  module NoEvGain
    private

    def distribute_ev_to(evable, enemy)
      return if $game_switches[Zenith::IN_BATTLE_SWITCH]

      super
    end
  end
end

Battle::Logic::ExpHandler.prepend(Zenith::NoEvGain)
