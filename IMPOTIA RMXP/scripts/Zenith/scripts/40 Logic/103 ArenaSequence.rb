# Zenith plugin - orchestrates one full arena encounter, split in THREE Ruby calls stitched
# together by NATIVE RPG Maker event commands (map108's event calls `prepare_challenger`, then
# does its own "Set Move Route"/"Wait until move route done" for the trainer's walk-in, then
# calls `run_battle`, then - as a SEPARATE, LATER command - calls `after_battle`).
#
# IMPORTANT (bug found & fixed 2026-09-22, walk freeze): the walk used to be driven by a
# hand-rolled `Graphics.update while character.move_route_forcing` loop here in Ruby - this froze
# the game solid. `Graphics.update` only flips the screen buffer, it does NOT drive
# `$game_map`/character logic (that's normally done by the outer main loop's `$scene.update`,
# which is exactly what's already mid-call when a Call Script command runs ours - calling it again
# recursively is not safe). Native "Set Move Route"/"Wait until move route done" event commands
# don't have this problem (already proven working before this refactor), so the walk stays there.
#
# IMPORTANT (bug found & fixed 2026-09-22, post-battle crash): `Battle::Scene#return_to_last_scene`
# ALWAYS does `$scene = Scene_Map.new` directly (bypassing `.main`, see
# 5_Battle_01_Scene.rb:507-510) as soon as the battle ends - win or lose. That fresh Scene_Map has
# no spriteset yet (`@spriteset` is only built by `main_begin`, called later by the top-level
# `$scene.main until $scene.nil?` loop in Z_main.rb, once control unwinds all the way back up).
# Calling `$scene.display_message` for the post-battle line right after
# `Zenith::BattleLauncher.start_battle` returns therefore crashed with
# `undefined method 'update' for nil:NilClass` in `Scene_Map#update_graphics` (`@spriteset.update`).
# Fix: `run_battle` now ONLY starts the battle and stores the result; the post-battle dialogue
# (`after_battle`) is called from a SEPARATE, LATER native Call Script command in the map event, so
# it only runs once the interpreter resumes on the freshly-initialized new Scene_Map.
#
# Full per-battle cycle (native commands in build_arena_scene.rb, wrapped in a Loop):
# prepare_challenger -> walk trainer in -> run_battle -> after_battle (trainer's line only) ->
# walk trainer out -> hide_trainer -> branch on the result (var 477 == 0 means defeat) ->
# defeat_wrapup (heal + "go see the Organisateur" + hide the Assistante, then Break Loop) OR
# victory_heal (heal) -> Show Choice Continuer/Faire une pause -> Continuer loops back to
# prepare_challenger, Faire une pause calls assistant_pause_exit, walks the Assistante out,
# hide_assistant, then Break Loop.
module Zenith
  # Switch that makes the "Dresseur du Zenith" event (map076, id 21) visible and lets it be moved
  TRAINER_VISIBLE_SWITCH = 481
  # Switch that makes the "Assistante du Zenith (arene)" event (map076, id 20) visible - shared
  # with the Assistante's event on map108, see CONVENTIONS.md
  ASSIST_VISIBLE_SWITCH = 480

  module ArenaSequence
    # Event id of "Dresseur du Zenith" on map076 (see md/ZONE_COMBAT.md)
    TRAINER_EVENT_ID = 21
    # Event id of "Assistante du Zenith (arene)" on map076 (see md/ZONE_COMBAT.md)
    ASSISTANT_EVENT_ID = 20

    # Speaker names: zenith_dialogues.json "ui_texts" (organizer_name / assistant_name); colors:
    # zenith_config.json (organizer_color, assistant_color, narration_color, trainer_color).

    class << self
      # The trainer picked by #prepare_challenger, read back by #run_battle and #after_battle -
      # all calls happen within the same continuous event execution, so plain module state is
      # safe here (only one Zenith battle sequence ever runs at a time).
      attr_accessor :current_trainer
      # Result of the last battle (:victory/:defeat/:flee/:wild_flee), set by #run_battle and
      # read by #after_battle once the new Scene_Map is ready (see file header, post-battle bug).
      attr_accessor :last_result
      # Tier the last battle was fought at, set by #run_battle and read by #after_battle.
      attr_accessor :last_tier
    end

    module_function

    # Variable storing the "mode rapide" (1 = on): skips the Assistante's heal announcement and the
    # question before Continuer/Pause, so a win goes straight to the choice (2026-09-23).
    QUICK_MODE_VARIABLE = 487

    def quick_mode?
      return $game_variables[QUICK_MODE_VARIABLE] == 1
    end

    # The Continuer / Faire une pause choice after a win (native Conditional Branch > Script in the
    # arena scene: true = keep going). The third entry toggles the quick mode and asks again.
    # Cancelling (B) counts as a pause, like the previous native choice did. All labels: "ui_texts".
    # @return [Boolean] true to continue with the next challenger
    def ask_continue
      loop do
        state = text(quick_mode? ? :quick_on : :quick_off)
        labels = [text(:continue_continue), text(:continue_pause), text(:continue_quick, Etat: state)]
        choice = $scene.display_message_and_wait(assist_line(text(:continue_prompt)), 1, *labels)
        return true if choice == 0
        return false unless choice == 2

        $game_variables[QUICK_MODE_VARIABLE] = quick_mode? ? 0 : 1
      end
    end


    # Organisateur's greeting when no tournament is paused: a one-line reminder of the records of
    # the modes the player has actually played, and ZP (nothing before the very first tournament).
    def organizer_status
      played = []
      Zenith::Format::ORDER.each do |key|
        Zenith::Format::LEVEL_SLOTS.each do |slot|
          games = Zenith::Format.get(:wins, key, slot) + Zenith::Format.get(:losses, key, slot)
          played << "#{Zenith::Format.run_label(key, slot)} #{Zenith::Format.get(:record, key, slot)}" if games > 0
        end
      end
      return if played.empty?

      narration_text(text(:organizer_status, Records: played.join(text(:records_separator)), ZP: $game_variables[479]))
    end

    # Welcome-back line on a resume (silent in quick mode).
    def resume_welcome
      return if quick_mode?

      assist_text(text(:resume_welcome))
    end

    # ---- Quick mode (2026-09-23, "le dresseur court, aucun dialogue nulle part, ca enchaine") ----
    # The arena scene has a second, dialogue-free branch (build_arena_scene.rb) that calls these:
    # the trainer runs in, fights, runs out, the party is healed on the spot (no walk, no jingle),
    # then straight to the Continuer / Pause / Mode rapide menu.

    # Quick #prepare_challenger: picks the trainer and makes him visible, no announcement.
    def prepare_challenger_quick
      self.current_trainer = Zenith::OpponentGenerator.pick_trainer_template
      set_switch(TRAINER_VISIBLE_SWITCH, true)
    end

    # Quick #run_battle: no intro line.
    # @param tier [Integer]
    def run_battle_quick(tier)
      self.last_result = Zenith::BattleLauncher.start_battle(tier, current_trainer)
      self.last_tier = tier
    end

    # Quick #after_battle: no trainer line, same variable updates.
    def after_battle_quick
      apply_battle_result(last_tier)
    end

    # Silent full heal, no choreography.
    def silent_heal
      $pokemon_party.heal_party
    end

    # Quick defeat wrap-up: silent heal and a one-line result (no dialogue).
    def defeat_wrapup_quick
      silent_heal
      narration_text(text(:quick_defeat, Serie: last_tier - 1))
    end

    # Quick pause: marks the run as paused, no line.
    def assistant_pause_quick
      $game_variables[476] = 1 # zenith_classique_etat - paused, resumable via the Organisateur
    end

    # Called from the arena scene on a FRESH start (not on a resume): the Assistante presents the
    # tournament, with the text of the run's format (dialogues json "format_presentation_lines") -
    # user request 2026-09-23, each format has its own explanation of how it works.
    def present_tournament
      return if quick_mode?

      Zenith::Content.format_presentation_lines(Zenith::Format.current_key).each { |line| assist_text(line) }
    end

    # Called from the Organisateur's menu ("Regles du tournoi"): asks which format's rules to
    # explain, then says them (dialogues json "format_rules_lines").
    def show_rules
      labels = Zenith::Format::ORDER.map { |key| Zenith::Format.label(key) } + [text(:back)]
      choice = $scene.display_message_and_wait(orga_line(text(:rules_prompt)), 1, *labels)
      return if choice.nil? || choice >= Zenith::Format::ORDER.size

      Zenith::Content.format_rules_lines(Zenith::Format::ORDER[choice]).each { |line| orga_text(line) }
    end

    # Step 1, called from the map event: pick a challenger and announce him. Does NOT set his map
    # sprite yet - that's #apply_trainer_sprite, called from a separate, later native command
    # (see its own comment for why).
    # @param tier [Integer] current streak tier (1-based) - only used to keep the API symmetrical
    def prepare_challenger(_tier = nil)
      trainer = Zenith::OpponentGenerator.pick_trainer_template
      self.current_trainer = trainer

      line = Zenith::Content.announce_lines_for(Zenith::Format.current_key).sample.to_s.sub('[Nom]', trainer[:name])
      assist_text(line)

      set_switch(TRAINER_VISIBLE_SWITCH, true)
    end

    # Step 1b, called from the map event a few frames after #prepare_challenger (after the native
    # wait that already sat between it and the walk-in move route - see build_arena_scene.rb):
    # sets the trainer's map sprite to match the challenger picked above.
    #
    # This can NOT be done inside #prepare_challenger itself. `Game_Event#refresh` (see
    # 4_Systems_003_Map_Engine.rb) only reapplies a page's graphic when the event's active page
    # actually changes, and resets `character_name` to that page's STATIC value from the event
    # data (e.g. the placeholder charset used when the event was first built) when it does - not
    # to whatever we assigned at runtime. Making the trainer visible flips his page (invisible ->
    # visible), which sets `$game_map.need_refresh`; that refresh is only processed on a LATER
    # frame (in Scene_Map's `sprite_set_update`), so a `character_name=` assigned in the same call
    # as the switch flip (the previous version of this code) got silently overwritten a frame
    # later by that page's static default - only "correct" by coincidence when a trainer's own
    # charset happened to match it (bug report 2026-09-22, see CHANGELOG.md). Setting it here
    # instead, after the native wait command has given that refresh time to already happen, makes
    # it the last thing to touch the sprite, so it reliably sticks.
    def apply_trainer_sprite
      character = $game_map.events[TRAINER_EVENT_ID]
      character.character_name = current_trainer[:charset] if character&.respond_to?(:character_name=)
    end

    # Step 2, called from the map event once the trainer has finished walking to his spot: his
    # intro line, then the battle itself. Does NOT show the post-battle line or apply its
    # consequences directly (see file header, post-battle crash bug) - that's #after_battle,
    # called from a separate, later native command.
    # @param tier [Integer] current streak tier (1-based)
    def run_battle(tier)
      trainer = current_trainer
      show_line(trainer, :intro)

      self.last_result = Zenith::BattleLauncher.start_battle(tier, trainer)
      self.last_tier = tier
      # Trainer stays visible here on purpose - he only leaves once #hide_trainer is called, after
      # the map event has walked him back to his spawn point (see build_arena_scene.rb).
    end

    # Step 3, called from the map event via a SEPARATE, LATER native Call Script command (never
    # right after #run_battle - see file header): show the trainer's defeat/victory line and
    # update the tier/record/ZP variables. No heal and no Assistante line here on purpose - the
    # player asked for the heal to happen once the trainer has visibly left (see #victory_heal/
    # #defeat_wrapup below), not the instant the battle ends.
    def after_battle
      trainer = current_trainer
      tier = last_tier

      show_line(trainer, last_result == :victory ? :defeat : :victory) if %i[victory defeat].include?(last_result)
      apply_battle_result(tier)
    end

    # Applies the result of the last battle to the tier / record / ZP / stats variables (shared by
    # #after_battle and the quick mode's #after_battle_quick, which skips every dialogue).
    # @param tier [Integer]
    def apply_battle_result(tier)
      case last_result
      when :victory

        # The record is per format (Zenith::Format) and tracks the best STREAK (win count), so it's
        # compared against `tier` (the streak just achieved by winning at that tier), not `tier + 1`
        # (the NEXT tier to fight) - a bug found while building the stats menu 2026-09-23.
        $game_variables[477] = tier + 1 # zenith_classique_palier (run in progress, shared)
        Zenith::Format.set(:record, [Zenith::Format.get(:record), tier].max)
        $game_variables[479] += Configs.zenith.zp_reward(tier) # zenith_zp (shared, no format bonus)
        Zenith::Format.set(:wins, Zenith::Format.get(:wins) + 1)
        $game_variables[482] = 0 # zenith_consecutive_losses - reset on any win
      when :defeat
        $game_variables[477] = 0 # zenith_classique_palier - streak reset
        Zenith::Format.set(:losses, Zenith::Format.get(:losses) + 1)
        $game_variables[482] += 1 # zenith_consecutive_losses
      end
    end

    # Called from the map event after #apply_heal, before #announce_continue_choice (victory
    # branch only) - md/ZENITH_DIALOGUES.md #10: every Configs.zenith.pause_every won fights in a
    # row (5, 10, 15...), with Configs.zenith.organizer_tangent_chance % odds, the Organisateur
    # interrupts over the talkie-walkie with something unrelated, and the Assistante briefly
    # replies before the normal Continuer/Pause question follows. `last_tier` is the streak that
    # was just achieved (see #after_battle - it's the win count itself, not the next tier).
    def maybe_organizer_tangent
      config = Configs.zenith
      return if config.pause_every <= 0 || last_tier % config.pause_every != 0
      return unless rand(100) < config.organizer_tangent_chance

      tangent = Zenith::Content.organizer_tangent_lines.sample
      return unless tangent

      narration_text(text(:tangent_intro))
      orga_text(tangent)
      assist_text(Zenith::Content.assistant_tangent_reply_lines.sample.to_s)
    end

    # Called from the Organisateur's event, greeting the player again after a defeat (already
    # met, no run currently paused) - md/ZENITH_DIALOGUES.md #11: he blames the Assistante behind
    # her back (she isn't present in this scene). Only fires if the player actually lost since
    # last time (zenith_consecutive_losses > 0): 1 isolated loss rolls
    # Configs.zenith.organizer_blame_chance %, 2+ in a row is systematic.
    def maybe_organizer_blame
      losses = $game_variables[482] # zenith_consecutive_losses
      return if losses <= 0

      if losses == 1
        return unless rand(100) < Configs.zenith.organizer_blame_chance

        line = Zenith::Content.organizer_blame_single_lines.sample
      else
        line = Zenith::Content.organizer_blame_repeated_lines.sample
      end
      return unless line

      orga_text(line)
    end

    # Called from the Organisateur's menu ("Statistiques" choice) - shows the player's lifetime
    # Zenith stats: record / wins / losses of EACH (format, level cap) combination
    # (Zenith::Format), then the run currently paused (if any) and the shared ZP. Two windows so
    # the text always fits. Texts: "ui_texts" stats_*.
    def show_statistics
      lines = [text(:stats_title)]
      Zenith::Format::ORDER.each do |key|
        Zenith::Format::LEVEL_SLOTS.each do |slot|
          lines << text(:stats_line, Mode: Zenith::Format.run_label(key, slot), Record: Zenith::Format.get(:record, key, slot),
                                     Victoires: Zenith::Format.get(:wins, key, slot), Defaites: Zenith::Format.get(:losses, key, slot))
        end
      end
      $scene.display_message_and_wait(lines.join("\n"))

      lines = []
      lines << text(:stats_paused, Mode: Zenith::Format.run_label, Serie: $game_variables[477] - 1) if $game_variables[476] == 1
      lines << text(:stats_zp, ZP: $game_variables[479])
      $scene.display_message_and_wait(lines.join("\n"))
    end

    # Step 4, called from the map event once the trainer has finished walking back to his spawn
    # point: makes him invisible again, ready for the next challenger.
    def hide_trainer
      set_switch(TRAINER_VISIBLE_SWITCH, false)
    end

    # Step 5a (victory branch, $game_variables[477] != 0), called once the trainer has left: the
    # Assistante announces she's going to heal the party. The map event then walks her towards
    # the player, plays the heal jingle/flash, calls #apply_heal, and walks her back (see
    # build_arena_scene.rb) before offering the Continuer/Faire une pause choice.
    def announce_heal
      return if quick_mode?

      assist_text(Zenith::Content.assistant_heal_lines.sample.to_s)
    end

    # Step 5a continued, called from the map event once the Assistante has walked next to the
    # player and the heal jingle/flash has played: actually heals the party. Silent on purpose -
    # the jingle (native commands) already gives the player feedback.
    def apply_heal
      $pokemon_party.heal_party
    end

    # Screen tone flash for the heal choreography - called from Ruby instead of the native
    # "Changer la teinte de l'ecran" event command (code 223) on purpose.
    #
    # IMPORTANT (bug found & fixed 2026-09-23, "la carte s'affiche vide dans RPG Maker"):
    # `LiteRGSS::Tone` is a native C-extension class with its own custom binary `_dump`/`_load`
    # (confirmed: `Marshal.dump(Tone.new(...))` produces a `u:` user-marshal blob, not a plain
    # ivar-based dump). RPG Maker XP's own native editor has ITS OWN, differently-implemented
    # `Tone` class with an incompatible byte layout. A `Tone` object embedded directly in an event
    # command's parameters and saved to .rxdata (via our Marshal-based map-building scripts) could
    # be read back fine by PSDK's engine (same LiteRGSS::Tone#_load) but made the WHOLE map file
    # fail to parse in the real RPG Maker XP editor - not just that event, the entire canvas
    # rendered blank. Every other object type we embed (AudioFile, MoveRoute, MoveCommand,
    # Condition, Graphic) is one of our own plain Ruby classes with no such native inheritance, so
    # only Tone was affected. Fix: never store a Tone object in a .rxdata file - do the tone
    # change from Ruby at runtime instead, exactly like this method.
    # @param red [Integer] -255..255
    # @param green [Integer] -255..255
    # @param blue [Integer] -255..255
    # @param gray [Integer] 0..255
    # @param frames [Integer] matches the native command's own frame parameter (doubled
    #   internally by the engine, see 1_RMXP_Scripts.rb#command_223)
    def flash_tone(red, green, blue, gray, frames)
      $game_screen.start_tone_change(Tone.new(red, green, blue, gray), frames * 2)
    end

    # Step 5a continued, called from the map event right before the native Continuer/Faire une
    # pause choice (md/ZENITH_DIALOGUES.md #9 step 8, "Beau combat ! Tu veux continuer ou faire
    # une pause ?") - was entirely missing before (the choice used to just pop up with no
    # framing line from the Assistante).
    def announce_continue_choice
      return if quick_mode?

      assist_text(Zenith::Content.assistant_continue_choice_lines.sample.to_s)
    end

    # Step 5b (defeat branch, $game_variables[477] == 0), called once the trainer has left: heal
    # the party and have the Assistante explain the run is over. The map event then hides her and
    # breaks out of the battle loop - no Continuer/Pause choice on a defeat (md/ZENITH_DIALOGUES.md
    # #9 "Si le joueur perd").
    def defeat_wrapup
      trainer = current_trainer
      streak = last_tier - 1
      $pokemon_party.heal_party

      line = Zenith::Content.assistant_defeat_lines.sample.to_s
                            .sub('[Nom]', trainer[:name]).sub('[Streak]', streak.to_s)
      assist_text(line)
      shop_hint
    end

    # After a defeat: the Assistante reminds the player of the ZP they can spend (only with a
    # chance of Configs.zenith.shop_hint_chance %, and only if at least one shop item is
    # affordable) - 2026-09-23, so ZP don't sit unused.
    def shop_hint
      return unless rand(100) < Configs.zenith.shop_hint_chance

      zp = $game_variables[479] # zenith_zp
      affordable = Zenith::Content.shop_battle_items.select { |entry| entry[:price] <= zp }
      return if affordable.empty?

      entry = affordable.max_by { |candidate| candidate[:price] }
      line = Zenith::Content.assistant_shop_hint_lines.sample
      return unless line

      assist_text(line.sub('[ZP]', zp.to_s).sub('[Objet]', data_item(entry[:item]).name))
    end

    # Called when the player picks "Faire une pause": marks the Classic run as paused (so the
    # Organisateur offers to resume it next time) and has the Assistante remind the player to go
    # see him to continue. The map event then walks her out and calls #hide_assistant.
    def assistant_pause_exit
      $game_variables[476] = 1 # zenith_classique_etat - paused, resumable via the Organisateur
      assist_text(Zenith::Content.assistant_pause_lines.sample.to_s)
    end

    # Called from the map event once the Assistante has finished walking off (pause) or right
    # after #defeat_wrapup (defeat, no walk-off choreography specified yet - see ROADMAP.md):
    # makes her invisible again.
    def hide_assistant
      set_switch(Zenith::ASSIST_VISIBLE_SWITCH, false)
    end

    # Show one random line from the trainer's tag dialogue pool
    # @param trainer [Hash]
    # @param pool [Symbol] :intro, :defeat or :victory
    def show_line(trainer, pool)
      lines = Zenith::Content.dialogue_pool(trainer[:tag], pool)
      return if lines.empty?

      $scene.display_message(":[name=#{trainer[:name]},#{Configs.zenith.trainer_color}]:#{lines.sample}")
    end

    # Show a line in the Assistante's name/color
    # @param text [String]
    def assist_text(text)
      $scene.display_message(assist_line(text))
    end

    # @return [String] the message string of a line said by the Assistante (name box + color)
    def assist_line(text)
      return ":[name=#{Zenith::Content.text(:assistant_name)},#{Configs.zenith.assistant_color}]:#{text}"
    end

    # Show a line in the Organisateur's name/color
    # @param text [String]
    def orga_text(text)
      $scene.display_message(orga_line(text))
    end

    # @return [String] the message string of a line said by the Organisateur (name box + color)
    def orga_line(text)
      return ":[name=#{Zenith::Content.text(:organizer_name)},#{Configs.zenith.organizer_color}]:#{text}"
    end

    # Show a narration line - colored, no name box
    # @param text [String]
    def narration_text(text)
      $scene.display_message(narration_line(text))
    end

    # @return [String] the message string of a narration line (color only)
    def narration_line(text)
      return "\\c[#{Configs.zenith.narration_color}]#{text}"
    end

    # A player-facing text of zenith_dialogues.json "ui_texts", see Zenith::Content.text
    # @param key [Symbol]
    # @return [String]
    def text(key, vars = {})
      return Zenith::Content.text(key, vars)
    end

    # Set a switch and force the map to re-evaluate every event's page right away. The native
    # "Control Switches" command does this automatically (`$game_map.need_refresh = true`, see
    # 1_RMXP_Scripts.rb command_121) but a plain `$game_switches[id] = value` from Ruby does not -
    # without it, an event's visibility (page condition) can lag behind or never update at all
    # until something else happens to trigger a refresh (bug found 2026-09-22: the Assistante
    # stayed visible on her exit tile after #hide_assistant, see CHANGELOG.md).
    # @param id [Integer] switch id
    # @param value [Boolean]
    def set_switch(id, value)
      $game_switches[id] = value
      $game_map.need_refresh = true
    end
  end
end
