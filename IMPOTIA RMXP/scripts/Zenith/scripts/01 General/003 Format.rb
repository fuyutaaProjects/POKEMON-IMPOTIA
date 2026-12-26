# Zenith plugin - tournament formats (Classique 1v1, Double 2v2) x level caps (60, 100).
# Design decided with the user 2026-09-23: same rules, same trainers/dialogues/shop/ZP for every
# format; ONLY the number of Pokemon fighting at once changes between formats, and the level of
# everybody (opponents' level AND the cap the player's Pokemon are scaled down to) changes between
# level caps. No ZP bonus for harder modes ("un autre mode similaire"). Each (format, level cap)
# combination keeps its own record / total wins / total losses.
#
# What is shared on purpose: the run in progress (zenith_classique_etat 476, zenith_classique_palier
# 477 - only ONE run can exist/be paused at a time, starting another mode requires abandoning the
# paused one first), ZP (479) and consecutive losses (482).
#
# Adding a format later (e.g. a 3v3 "Triple") = one more entry in ORDER/DEFINITIONS with fresh
# variable ids. NOTE: PSDK's 3v3 battle UI needs images missing from this project
# (graphics/interface/battle/*_3v3.png), so a Triple format also needs that artwork.
module Zenith
  module Format
    # Variable storing the format of the run in progress / paused (index in ORDER, 0 = Classique).
    # Internal like the other Zenith variables - no need to name it in RPG Maker's database.
    VARIABLE = 483

    # Variable storing the level cap slot of the run in progress / paused (0 = Configs.zenith.level_cap,
    # 1 = Configs.zenith.level_cap_high).
    LEVEL_VARIABLE = 488

    ORDER = %i[classic double].freeze

    # Level cap slots (index into a definition's :stats, value = LEVEL_VARIABLE)
    LEVEL_SLOTS = [0, 1].freeze

    # label: shown to the player; vs_type: Pokemon fighting at once on each side (PSDK BattleInfo);
    # stats: per level cap slot, variable ids of the record / total wins / total losses
    # (Classique level 60 keeps its original ids).
    DEFINITIONS = {
      classic: {
        label: 'Classique', vs_type: 1,
        stats: [{record: 478, wins: 480, losses: 481}, {record: 489, wins: 490, losses: 491}]
      },
      double: {
        label: 'Double', vs_type: 2,
        stats: [{record: 484, wins: 485, losses: 486}, {record: 492, wins: 493, losses: 494}]
      }
    }.freeze

    module_function

    # @return [Symbol] format of the run in progress (Classique if never chosen)
    def current_key
      return ORDER[$game_variables[VARIABLE]] || ORDER.first
    end

    # @return [Integer] level cap slot of the run in progress (0 if never chosen)
    def current_level_slot
      return $game_variables[LEVEL_VARIABLE].clamp(0, LEVEL_SLOTS.size - 1)
    end

    # @param key [Symbol]
    # @return [Hash]
    def definition(key = current_key)
      return DEFINITIONS.fetch(key)
    end

    # @return [String] the format's name (zenith_dialogues.json "ui_texts" format_label_<key>)
    def label(key = current_key)
      return Zenith::Content.text("format_label_#{key}")
    end

    # @return [Integer] number of Pokemon fighting at once on each side
    def vs_type(key = current_key)
      return definition(key)[:vs_type]
    end

    # @param slot [Integer] level cap slot
    # @return [Integer] level of every opponent, and cap the player's Pokemon are scaled down to
    def level_cap(slot = current_level_slot)
      return slot == 1 ? Configs.zenith.level_cap_high : Configs.zenith.level_cap
    end

    # @return [String] e.g. "Double niv. 100" - the run's mode as shown to the player
    def run_label(key = current_key, slot = current_level_slot)
      return "#{label(key)} niv. #{level_cap(slot)}"
    end

    # @param stat [Symbol] :record, :wins or :losses
    # @return [Integer]
    def get(stat, key = current_key, slot = current_level_slot)
      return $game_variables[definition(key)[:stats][slot][stat]]
    end

    # @param stat [Symbol] :record, :wins or :losses
    # @param value [Integer]
    def set(stat, value, key = current_key, slot = current_level_slot)
      $game_variables[definition(key)[:stats][slot][stat]] = value
    end

    # Called from the Organisateur (Zenith::Organizer.start_tournament) when the player picks
    # "Participer au tournoi": asks the format, then the level cap, checks the player can field the
    # team, warns about Pokemon under the level cap, stores the choices and silently heals the whole
    # party. Texts: zenith_dialogues.json "ui_texts".
    # @return [Boolean] true if a run of the chosen mode can start
    def choose_for_new_run
      key_index = ask_format
      return false unless key_index

      needed = DEFINITIONS[ORDER[key_index]][:vs_type]
      # The party is healed silently on registration (below), so only eggs can't fight.
      if $actors.count { |pokemon| !pokemon.egg? } < needed
        $scene.display_message(organizer_line(text(:not_enough_pokemon, Nombre: needed)))
        return false
      end

      slot = ask_level_cap
      return false unless slot
      return false unless confirm_party_levels(level_cap(slot))
      return false if needed > 1 && !confirm_lead_pokemon(needed)

      $game_variables[VARIABLE] = key_index
      $game_variables[LEVEL_VARIABLE] = slot
      # Every tournament starts with a full-health party (user request 2026-09-23) - silent on
      # purpose, no dialogue/jingle (the heals between fights are the Assistante's show).
      $pokemon_party.heal_party
      return true
    end

    # @return [Integer, nil] index in ORDER, nil if cancelled
    def ask_format
      labels = ORDER.map { |key| label(key) } + [text(:cancel)]
      choice = $scene.display_message_and_wait(organizer_line(text(:format_prompt)), 1, *labels)
      return nil if choice.nil? || choice >= ORDER.size

      return choice
    end

    # @return [Integer, nil] level cap slot, nil if cancelled
    def ask_level_cap
      labels = LEVEL_SLOTS.map { |slot| text(:level_option, Niveau: level_cap(slot)) } + [text(:cancel)]
      choice = $scene.display_message_and_wait(organizer_line(text(:level_prompt)), 1, *labels)
      return nil if choice.nil? || choice >= LEVEL_SLOTS.size

      return choice
    end

    # Warns about party Pokemon under the level cap and lets the player register anyway or not
    # (user request 2026-09-23).
    # @param cap [Integer]
    # @return [Boolean] true to go on
    def confirm_party_levels(cap)
      weak = $actors.reject(&:egg?).select { |pokemon| pokemon.level < cap }
      return true if weak.empty?

      names = weak.first(4).map { |pokemon| "#{pokemon.given_name} (Nv.#{pokemon.level})" }
      names << text(:level_warning_more, Nombre: weak.size - 4) if weak.size > 4
      # Two windows on purpose: a long text next to a choice list gets cut off.
      $scene.display_message(organizer_line(text(:level_warning, Niveau: cap, Liste: names.join(', '))))
      choice = $scene.display_message_and_wait(organizer_line(text(:level_confirm_prompt, Niveau: cap)), 1, text(:level_confirm_yes), text(:level_confirm_no))
      return true if choice == 0

      $scene.display_message(organizer_line(text(:level_declined)))
      return false
    end

    # In Double the first Pokemon of the party open the fight: shows them and lets the player
    # reorder the team before registering (2026-09-23, replaces "warn about the team's roles").
    # @param count [Integer] number of Pokemon that fight at once
    # @return [Boolean] true to go on
    def confirm_lead_pokemon(count)
      leads = $actors.reject(&:egg?).first(count).map(&:given_name)
      prompt = organizer_line(text(:lead_prompt, Nombre: count, Liste: leads.join(text(:lead_and))))
      return true if $scene.display_message_and_wait(prompt, 1, text(:lead_yes), text(:lead_no)) == 0

      $scene.display_message(organizer_line(text(:lead_declined)))
      return false
    end

    # @param text [String]
    # @return [String] a message in the Organisateur's name/color
    def organizer_line(text)
      return Zenith::ArenaSequence.orga_line(text)
    end

    # A player-facing text of zenith_dialogues.json "ui_texts", see Zenith::Content.text
    # @param key [Symbol]
    # @return [String]
    def text(key, vars = {})
      return Zenith::Content.text(key, vars)
    end
  end
end
