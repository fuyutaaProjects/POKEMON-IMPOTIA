# Zenith plugin - debug-only Pokemon editor, hooked to the "TP Zenith (debug)" NPC on map076
# (and its map044 twin). Not part of the actual Zenith tournament - a pure testing convenience
# requested by the user (2026-09-23) to quickly set up a team (level/IV/nature/ability) without
# grinding, on top of the NPC's existing "teleport to the Organisateur" shortcut.
#
# Uses `$scene.display_message_and_wait(message, start, *choices)` (4_Systems_004_Message.rb)
# for every submenu instead of native "Show Choices" event commands - that native command is
# capped at 4 options, not enough for e.g. a 5-way "which stat to raise" nature picker.
# `display_message_and_wait` has no such cap (it's the same choice-list API used by the bag/
# party menus) and is just as safe to call here as `$scene.display_message` already is elsewhere
# on the map (ArenaSequence.rb) - this all runs on the map, never right after a battle, so none
# of the post-battle Scene_Map/scene-swap crash history applies here.
#
# IMPORTANT (bug found & fixed 2026-09-23, wrong branch taken): `display_message_and_wait`
# returns a 0-BASED index (`@choice_window.index`, a plain Window_Selectable - first choice is
# index 0), NOT 1-based despite the method's own `start` parameter doc saying "1..nb_choice" (that
# doc is about the initial cursor position, a different thing from the returned result). The first
# version of this file compared the result against 1/2/3/4/5, so every branch was off by one -
# "Donner de l'argent" (real index 2) matched `when 3` (nothing) and fell through to nothing
# useful while the NEXT option's handler ended up misfiring, and "Terminer" (real index 4) hit
# `edit_ability` instead of breaking the loop. Fixed by comparing against 0/1/2/3 (or indexing
# arrays with the raw `choice`) everywhere in this file.
module Zenith
  module DebugTools
    LEVEL_CHOICES = [50, 75, 100].freeze

    # The 5 non-HP stats a nature can raise/lower. HP is never affected by nature (real Pokemon
    # rule, respected by this project's Data/Studio/natures/*.json too).
    NATURE_STAT_KEYS = %i[atk dfe spd ats dfs].freeze
    STAT_LABELS = {
      hp: 'PV', atk: 'Attaque', dfe: 'Defense',
      spd: 'Vitesse', ats: 'Attaque Speciale', dfs: 'Defense Speciale'
    }.freeze
    # Order requested by the user for the IV submenu (PV, Attaque, Attaque Spe, Defense, Def Spe,
    # Vitesse) - deliberately different from NATURE_STAT_KEYS's order.
    IV_STAT_KEYS = %i[hp atk ats dfe dfs spd].freeze

    # Fixed amounts offered by #give_money/#give_zp - a debug tool doesn't need free numeric
    # entry (that needs the native "Input a Number" command, a lot more plumbing than a choice
    # list), a handful of convenient round amounts covers the need.
    MONEY_CHOICES = [1_000, 10_000, 100_000].freeze
    ZP_CHOICES = [50, 500, 5_000].freeze

    module_function

    # Single entry point called from the map event (native Call Script) - see
    # build_map076_tp_event.rb / update_debug_tp_menu.rb (debug room + arena NPCs) for how the
    # NPC calls this. Everything is one Ruby-driven menu (not a native "Show Choices") so it isn't
    # capped at 4 options.
    def open_menu
      choice = $scene.display_message_and_wait(
        'Menu debug Zenith - que veux-tu faire ?', 1,
        "Teleporter vers l'Organisateur", 'Teleporter vers la salle de debug',
        'Editer un Pokemon', 'Donner un Pokemon', "Donner de l'argent",
        'Donner des ZP', 'Regler le palier', 'Verifier la configuration', 'Fermer'
      )
      case choice
      when 0 then teleport_to_organisateur
      when 1 then teleport_to_debug_room
      when 2 then edit_pokemon_flow
      when 3 then give_pokemon_flow
      when 4 then give_money
      when 5 then give_zp
      when 6 then set_tier
      when 7 then check_config
      end
    end

    # Replicates event command 201 "Transfer Player" (designation=direct) - see its
    # implementation in 1_RMXP_Scripts.rb#command_201 - since we're now driving the whole NPC
    # menu from Ruby instead of native commands. Same destination as before: map108 (53,6),
    # right next to the Organisateur du Zenith, facing up.
    def teleport_to_organisateur
      $game_temp.player_transferring = true
      $game_temp.player_new_map_id = 108
      $game_temp.player_new_x = 53 + Yuki::MapLinker.get_OffsetX
      $game_temp.player_new_y = 6 + Yuki::MapLinker.get_OffsetY
      $game_temp.player_new_direction = 8 # face up
    end

    # Reverse of #teleport_to_organisateur - requested by the user (2026-09-23) so the debug menu
    # also works as a shortcut FROM the arena BACK to the debug room, not just the other way
    # around. Lands right next to the "TP Zenith (debug)" NPC on map044 (x=20,y=11 - see
    # build_debug_tp_event.rb), one tile south of it, facing up.
    def teleport_to_debug_room
      $game_temp.player_transferring = true
      $game_temp.player_new_map_id = 44
      $game_temp.player_new_x = 20 + Yuki::MapLinker.get_OffsetX
      $game_temp.player_new_y = 12 + Yuki::MapLinker.get_OffsetY
      $game_temp.player_new_direction = 8 # face up
    end

    def give_money
      choice = $scene.display_message_and_wait('Combien d\'argent ?', 1, *MONEY_CHOICES.map { |n| "+#{n}" })
      return unless choice

      $game_party.gain_gold(MONEY_CHOICES[choice])
    end

    # Highest tier that can be typed in #set_tier
    TIER_MAX = 999

    # Sets the tier of the NEXT fight (variable 477, zenith_classique_palier, read when a tournament
    # starts/resumes) to any number typed by the player - a debug shortcut to test the high tiers
    # (harder opponents, held items, the stat boost from tier 50...) without winning every fight
    # before them (2026-09-23). Only changes a tournament that isn't in a fight right now.
    def set_tier
      typed = ask_text("Palier de depart (1 a #{TIER_MAX}) ?", 3, GamePlay::NumberInput)
      return if typed.nil? || typed.strip.empty?

      tier = typed.to_i.clamp(1, TIER_MAX)
      $game_variables[477] = tier # zenith_classique_palier
      $scene.display_message_and_wait("Le prochain combat se jouera au palier #{tier}.")
    end

    # Runs Zenith::Validator (108 Validator.rb) on demand and shows the result.
    def check_config
      $scene.display_message_and_wait(Zenith::Validator.summary(Zenith::Validator.report))
    end

    def give_zp
      choice = $scene.display_message_and_wait('Combien de ZP ?', 1, *ZP_CHOICES.map { |n| "+#{n}" })
      return unless choice

      $game_variables[479] += ZP_CHOICES[choice] # zenith_zp
    end

    # Called by #open_menu ("Editer un Pokemon" choice).
    def edit_pokemon_flow
      pokemon = pick_party_pokemon
      return unless pokemon

      loop do
        choice = $scene.display_message_and_wait(
          "Modifier #{pokemon.given_name} - que veux-tu changer ?", 1,
          'Niveau', 'IV', 'EV', 'Nature', 'Talent', 'Capacites', 'Shiny', 'Terminer'
        )
        case choice
        when 0 then edit_level(pokemon)
        when 1 then edit_ivs(pokemon)
        when 2 then edit_evs(pokemon)
        when 3 then edit_nature(pokemon)
        when 4 then edit_ability(pokemon)
        when 5 then edit_moveset(pokemon)
        when 6 then edit_shiny(pokemon)
        else break # Terminer (index 7), or the message window was cancelled (nil)
        end
      end

      pokemon.hp = pokemon.max_hp # keep HP/status consistent after any stat change
    end

    # Called by #open_menu ("Donner un Pokemon" choice) - requested by the user (2026-09-23):
    # give any Pokemon by searching its name instead of scrolling a flat species list.
    def give_pokemon_flow
      species = search_pokemon_species
      return unless species

      level_choice = $scene.display_message_and_wait('Quel niveau ?', 1, *LEVEL_CHOICES.map(&:to_s))
      return unless level_choice

      pokemon = PFM::Pokemon.generate_from_hash(id: species.db_symbol, level: LEVEL_CHOICES[level_choice])
      result = PFM.game_state.add_pokemon(pokemon) # true = party, Integer = PC box index, false = full
      if result == false
        $scene.display_message_and_wait("Impossible d'ajouter #{species.name} (equipe et PC pleins).")
      elsif result == true
        $scene.display_message_and_wait("#{species.name} (Nv.#{pokemon.level}) ajoute a l'equipe !")
      else
        $scene.display_message_and_wait("#{species.name} (Nv.#{pokemon.level}) envoye au PC (equipe pleine).")
      end
    end

    # Opens the standard PSDK party-selection menu (same one field moves like Surf use to ask
    # "which Pokemon") and returns the chosen PFM::Pokemon, or nil if the player cancelled.
    # @return [PFM::Pokemon, nil]
    def pick_party_pokemon
      selected = nil
      GamePlay.open_party_menu_to_select_pokemon($actors) { |scene| selected = scene.return_data }
      return nil unless selected && selected >= 0

      return $actors[selected]
    end

    # @param pokemon [PFM::Pokemon]
    def edit_level(pokemon)
      choice = $scene.display_message_and_wait('Quel niveau ?', 1, *LEVEL_CHOICES.map(&:to_s))
      return unless choice

      pokemon.level = LEVEL_CHOICES[choice]
      pokemon.hp = pokemon.max_hp
    end

    # @param pokemon [PFM::Pokemon]
    def edit_ivs(pokemon)
      labels = ['Tout a 31'] + IV_STAT_KEYS.map { |key| STAT_LABELS[key] }
      choice = $scene.display_message_and_wait('Quel IV mettre a 31 ?', 1, *labels)
      return unless choice

      if choice == 0
        IV_STAT_KEYS.each { |key| pokemon.send(:"iv_#{key}=", 31) }
      else
        pokemon.send(:"iv_#{IV_STAT_KEYS[choice - 1]}=", 31)
      end
      pokemon.hp = pokemon.max_hp
    end

    # EV editor - requested by the user (2026-09-23): raise a single stat's EV (respecting both
    # the real per-stat cap and the 510 total cap, via PFM::Pokemon#add_ev_<stat> - same safe
    # methods the engine itself uses for Vitamins/EV-boosting berries, see 3_Studio.rb) or wipe
    # every EV back to 0.
    # @param pokemon [PFM::Pokemon]
    def edit_evs(pokemon)
      labels = ['Reinitialiser (tout a 0)'] + IV_STAT_KEYS.map { |key| STAT_LABELS[key] }
      choice = $scene.display_message_and_wait("EV actuels (#{pokemon.total_ev}/#{Configs.stats.max_total_ev}) : #{ev_summary(pokemon)}", 1, *labels)
      return unless choice

      if choice == 0
        reset_evs(pokemon)
      else
        raise_ev(pokemon, IV_STAT_KEYS[choice - 1])
      end
    end

    # @param pokemon [PFM::Pokemon]
    # @return [String]
    def ev_summary(pokemon)
      IV_STAT_KEYS.map { |key| "#{STAT_LABELS[key]}:#{pokemon.send(:"ev_#{key}")}" }.join(' ')
    end

    # @param pokemon [PFM::Pokemon]
    def reset_evs(pokemon)
      IV_STAT_KEYS.each { |key| pokemon.send(:"ev_#{key}=", 0) }
      pokemon.hp = pokemon.max_hp # ev_hp reset changes max_hp
      $scene.display_message_and_wait('EV reinitialisees a 0.')
    end

    # @param pokemon [PFM::Pokemon]
    # @param stat [Symbol] one of IV_STAT_KEYS
    def raise_ev(pokemon, stat)
      before = pokemon.send(:"ev_#{stat}")
      pokemon.send(:"add_ev_#{stat}", Configs.stats.max_stat_ev, pokemon.total_ev)
      pokemon.hp = pokemon.max_hp if stat == :hp
      after = pokemon.send(:"ev_#{stat}")
      if after > before
        $scene.display_message_and_wait("EV #{STAT_LABELS[stat]} : #{before} -> #{after} (total #{pokemon.total_ev}/#{Configs.stats.max_total_ev}).")
      else
        $scene.display_message_and_wait("Impossible d'augmenter l'EV #{STAT_LABELS[stat]} (deja au maximum ou budget total de #{Configs.stats.max_total_ev} epuise).")
      end
    end

    # Shiny toggle - requested by the user (2026-09-23). Uses PFM::Pokemon#shiny= directly
    # (4_Systems_000_General_1_PFM.rb) which forces the shiny-roll bits regardless of the
    # Pokemon's actual capture code, same mechanism the engine uses for scripted shiny gifts.
    # @param pokemon [PFM::Pokemon]
    def edit_shiny(pokemon)
      if pokemon.shiny?
        pokemon.shiny = false
        $scene.display_message_and_wait("#{pokemon.given_name} n'est plus shiny.")
      else
        pokemon.shiny = true
        $scene.display_message_and_wait("#{pokemon.given_name} est maintenant shiny !")
      end
    end

    # Nature picker: instead of a flat 20-entry list (the 25 natures minus the 5 neutral ones
    # the user asked to exclude - "qui donnent des effets"), the player picks which stat to raise
    # then which of the remaining 4 to lower, and the matching nature is looked up from the real
    # game data (Data/Studio/natures/*.json) - no need to hardcode all 20 name/effect pairs, and
    # it stays correct even if the fangame's nature data changes.
    # @param pokemon [PFM::Pokemon]
    def edit_nature(pokemon)
      raise_choice = $scene.display_message_and_wait('Augmenter quelle stat ?', 1, *NATURE_STAT_KEYS.map { |key| STAT_LABELS[key] })
      return unless raise_choice

      raise_stat = NATURE_STAT_KEYS[raise_choice]
      lowerable = NATURE_STAT_KEYS - [raise_stat]
      lower_choice = $scene.display_message_and_wait('Diminuer quelle stat ?', 1, *lowerable.map { |key| STAT_LABELS[key] })
      return unless lower_choice

      lower_stat = lowerable[lower_choice]
      nature = find_nature(raise_stat, lower_stat)
      return unless nature

      pokemon.instance_variable_set(:@nature, nature.id)
    end

    # @param raise_stat [Symbol] one of NATURE_STAT_KEYS
    # @param lower_stat [Symbol] one of NATURE_STAT_KEYS, different from raise_stat
    # @return [Studio::Nature, nil]
    def find_nature(raise_stat, lower_stat)
      result = nil
      each_data_nature do |nature|
        next unless nature.send(raise_stat) == 110 && nature.send(lower_stat) == 90

        result = nature
      end
      return result
    end

    # @param pokemon [PFM::Pokemon]
    def edit_ability(pokemon)
      abilities = pokemon.data.abilities.uniq
      labels = abilities.map { |db_symbol| data_ability(db_symbol).name }
      choice = $scene.display_message_and_wait('Quel talent choisir ?', 1, *labels)
      return unless choice

      pokemon.instance_variable_set(:@ability, data_ability(abilities[choice]).id)
    end

    # Cap applied to search results (species/moves) so the Ruby-driven choice list stays
    # scrollable/usable instead of dumping hundreds of entries at once - user asked for "search by
    # name", not "browse the full dex/movedex" (2026-09-23).
    SEARCH_RESULTS_MAX = 30

    # Moveset submenu - requested by the user (2026-09-23): learn/forget/replace a move on top of
    # the existing level/IV/nature/talent editor. Built directly on PFM::Pokemon#learn_skill/
    # #forget_skill/#replace_skill_index (4_Systems_000_General_1_PFM.rb) rather than the built-in
    # GamePlay::MoveTeaching/Move_Reminder scenes, so it stays consistent with this file's existing
    # Ruby-menu style and doesn't need move-learn "sources" (level-up/TM/tutor) bookkeeping.
    # @param pokemon [PFM::Pokemon]
    def edit_moveset(pokemon)
      loop do
        known = pokemon.skills_set.map(&:name).join(', ')
        choice = $scene.display_message_and_wait(
          "Capacites de #{pokemon.given_name} : #{known}", 1,
          'Apprendre une capacite', 'Oublier une capacite', 'Remplacer une capacite', 'Retour'
        )
        case choice
        when 0 then learn_move_flow(pokemon)
        when 1 then forget_move_flow(pokemon)
        when 2 then replace_move_flow(pokemon)
        else break
        end
      end
    end

    # @param pokemon [PFM::Pokemon]
    def learn_move_flow(pokemon)
      move = search_move
      return unless move

      if pokemon.skill_learnt?(move.db_symbol)
        $scene.display_message_and_wait("#{pokemon.given_name} connait deja #{move.name}.")
        return
      end

      if pokemon.skills_set.size < 4
        pokemon.learn_skill(move.db_symbol)
        $scene.display_message_and_wait("#{pokemon.given_name} a appris #{move.name} !")
      else
        slot = pick_skill_slot(pokemon, "Moveset complet (4/4). Remplacer quelle capacite par #{move.name} ?")
        return unless slot

        pokemon.replace_skill_index(slot, move.db_symbol)
        $scene.display_message_and_wait("#{pokemon.given_name} a appris #{move.name} !")
      end
    end

    # @param pokemon [PFM::Pokemon]
    def forget_move_flow(pokemon)
      if pokemon.skills_set.size <= 1
        $scene.display_message_and_wait("#{pokemon.given_name} ne connait qu'une seule capacite, impossible de l'oublier.")
        return
      end

      slot = pick_skill_slot(pokemon, 'Quelle capacite oublier ?')
      return unless slot

      forgotten = pokemon.skills_set[slot]
      pokemon.forget_skill(forgotten.db_symbol)
      $scene.display_message_and_wait("#{pokemon.given_name} a oublie #{forgotten.name}.")
    end

    # @param pokemon [PFM::Pokemon]
    def replace_move_flow(pokemon)
      if pokemon.skills_set.empty?
        $scene.display_message_and_wait("#{pokemon.given_name} ne connait aucune capacite.")
        return
      end

      slot = pick_skill_slot(pokemon, 'Quelle capacite remplacer ?')
      return unless slot

      old_name = pokemon.skills_set[slot].name
      move = search_move
      return unless move

      pokemon.replace_skill_index(slot, move.db_symbol)
      $scene.display_message_and_wait("#{pokemon.given_name} a appris #{move.name} a la place de #{old_name} !")
    end

    # @param pokemon [PFM::Pokemon]
    # @param prompt [String]
    # @return [Integer, nil] index in pokemon.skills_set, or nil if cancelled
    def pick_skill_slot(pokemon, prompt)
      labels = pokemon.skills_set.map(&:name)
      return $scene.display_message_and_wait(prompt, 1, *labels)
    end

    # @return [Studio::Creature, nil]
    def search_pokemon_species
      query = ask_text('Rechercher un Pokemon (nom)')
      return nil if query.nil? || query.strip.empty?

      matches = each_data_creature.select { |creature| creature.name.downcase.include?(query.downcase) }.first(SEARCH_RESULTS_MAX)
      if matches.empty?
        $scene.display_message_and_wait("Aucun Pokemon trouve pour \"#{query}\".")
        return nil
      end

      choice = $scene.display_message_and_wait("Resultats (#{matches.size}) :", 1, *matches.map(&:name))
      return nil unless choice

      return matches[choice]
    end

    # @return [Studio::Move, nil]
    def search_move
      query = ask_text('Rechercher une capacite (nom)')
      return nil if query.nil? || query.strip.empty?

      matches = each_data_move.select { |move| move.name.downcase.include?(query.downcase) }.first(SEARCH_RESULTS_MAX)
      if matches.empty?
        $scene.display_message_and_wait("Aucune capacite trouvee pour \"#{query}\".")
        return nil
      end

      choice = $scene.display_message_and_wait("Resultats (#{matches.size}) :", 1, *matches.map(&:name))
      return nil unless choice

      return matches[choice]
    end

    # Opens the engine's native text-input scene (4_Systems_205_Input.rb, GamePlay::NameInput) -
    # the same one used to name the player/a Pokemon/a PC box - with a custom phrase and no
    # portrait (character_filename = nil, safe: NameInputUI#create_character_sprite no-ops on nil).
    # @param phrase [String] instruction shown above the text field
    # @param max_char [Integer]
    # @return [String, nil] entered text, or nil if the player left it empty and cancelled
    # @param input_class [Class] GamePlay::NameInput (any text) or GamePlay::NumberInput (digits only)
    def ask_text(phrase, max_char = 15, input_class = GamePlay.string_input_class)
      result = nil
      $scene.call_scene(input_class, '', max_char, nil, phrase: phrase) { |scene| result = scene.return_name }
      return result
    end
  end
end
