# Zenith plugin - procedural opponent generation.
# Design reference: pokemon UMPOTIA DEV/md/ZENITH.md (section 4, the difficulty formula).
# Verified against the real PSDK API (data_creature, each_data_creature, data_creature_form,
# Studio::CreatureForm::Evolution, PFM::Pokemon.generate_from_hash) using the PSDK source bundled
# with Pokemon Studio (psdk-binaries/pokemonsdk/scripts), since PSDK's engine is not in this repo.
# Trainer roster and Pokemon/move blacklists come from Zenith::Content (Data/configs/plugins/
# zenith_trainers.json, zenith_blacklist.json) - see that file's header for why.
module Zenith
  module OpponentGenerator
    module_function

    # Pick a random trainer template (name/tag/sprites) for a new Zenith challenger
    # @return [Hash] one entry of Zenith::Content.trainers
    def pick_trainer_template
      Zenith::Content.trainers.sample
    end

    # Build a full opponent party for the given Zenith tier. No two Pokemon in the same team share
    # a species (user request 2026-09-22) - different forms of the same species still count as a
    # duplicate here, only the db_symbol is compared.
    # @param tier [Integer] current streak tier (1-based)
    # @param team_size [Integer] number of Pokemon to generate (6 for the Classic format)
    # @return [Array<PFM::Pokemon>]
    def generate_party(tier, team_size = 6)
      used_species = []
      Array.new(team_size) do
        pokemon = generate_pokemon(tier, exclude: used_species)
        used_species << pokemon.db_symbol
        pokemon
      end
    end

    # Build a single generated opponent for the given Zenith tier
    # @param tier [Integer]
    # @param exclude [Array<Symbol>] species already picked for this team, not to be repeated
    # @return [PFM::Pokemon]
    def generate_pokemon(tier, exclude: [])
      config = Configs.zenith
      db_symbol, form = pick_species(tier, exclude: exclude)
      creature_form = data_creature_form(db_symbol, form)

      hash = {
        id: db_symbol,
        form: form,
        level: Zenith::Format.level_cap,
        bonus: distribute_evs(creature_form, config.ev_total(tier))
      }
      hash[:item] = config.held_item_pool.sample.to_sym if rand(100) < config.held_item_chance(tier) && config.held_item_pool.any?

      pokemon = PFM::Pokemon.generate_from_hash(hash)
      apply_move_blacklist!(pokemon, creature_form)
      ensure_attacking_moves!(pokemon, creature_form)
      apply_stat_boost!(pokemon, tier)
      pokemon.hp = pokemon.max_hp # max HP may have changed (stat boost)
      return pokemon
    end

    # Guarantees at least Configs.zenith.min_attacking_moves attacking moves (2026-09-23, "certains
    # pokemon n'ont qu'une attaque"): the engine's own moveset is the 4 highest-level moves, which
    # for a few species is 3 status moves + 1 attack. Status moves (last slot first) are swapped for
    # the best attack the species can legitimately learn (#best_attacking_move); a species with a
    # free slot just learns it. Attacks are never removed.
    # @param pokemon [PFM::Pokemon]
    # @param creature_form [Studio::CreatureForm]
    def ensure_attacking_moves!(pokemon, creature_form)
      minimum = Configs.zenith.min_attacking_moves
      return if minimum <= 0

      loop do
        break if pokemon.skills_set.count { |skill| attacking_move?(skill.db_symbol) } >= minimum

        replaced = pokemon.skills_set.reverse.find { |skill| !attacking_move?(skill.db_symbol) }
        break if replaced.nil? && pokemon.skills_set.size >= 4

        candidate = best_attacking_move(pokemon, creature_form)
        break unless candidate

        pokemon.forget_skill(replaced.db_symbol) if pokemon.skills_set.size >= 4
        pokemon.learn_skill(candidate)
      end
    end

    # @param db_symbol [Symbol]
    # @return [Boolean] whether the move is physical or special
    def attacking_move?(db_symbol)
      return %w[physical special].include?(data_move(db_symbol).category.to_s)
    end

    # Best attack the species can learn and doesn't know: power x accuracy, x1.5 if same-type
    # (STAB), x1.2 if it uses the species' stronger attacking stat (x0.8 otherwise), x0.5 for each
    # attack of that type the Pokemon already has (variety). Learnable by
    # level (up to the Pokemon's level), tech or tutor - like #pick_replacement_move.
    # @param pokemon [PFM::Pokemon]
    # @param creature_form [Studio::CreatureForm]
    # @return [Symbol, nil]
    def best_attacking_move(pokemon, creature_form)
      known = pokemon.skills_set.map(&:db_symbol)
      types = [creature_form.type1, creature_form.type2].compact
      preferred = creature_form.base_atk >= creature_form.base_ats ? 'physical' : 'special'
      unreliable_moves = Configs.zenith.unreliable_moves.map(&:to_sym)
      known_attack_types = known.select { |db_symbol| attacking_move?(db_symbol) }.map { |db_symbol| data_move(db_symbol).type }

      scored = creature_form.move_set.filter_map do |entry|
        next if known.include?(entry.move) || unreliable_moves.include?(entry.move)
        next if Zenith::Content.move_blacklisted?(entry.move)
        next if entry.level_learnable? && entry.level > pokemon.level
        next if entry.breed_learnable? || entry.evolution_learnable?

        data = data_move(entry.move)
        next unless %w[physical special].include?(data.category.to_s)
        next if data.power.to_i < 40

        accuracy = data.accuracy.to_i
        accuracy = 100 if accuracy <= 0
        score = data.power * [accuracy, 100].min / 100.0
        score *= 1.5 if types.include?(data.type)
        score *= data.category.to_s == preferred ? 1.2 : 0.8
        score *= 0.5**known_attack_types.count(data.type) # coverage: each attack of the same type already owned halves the score
        [score, entry.move]
      end
      return scored.max_by(&:first)&.last
    end

    # Raises the base stats of the opponent according to the tier (see Zenith::StatBoost and
    # Configs.zenith.stat_boost_tiers/percents/excluded).
    # @param pokemon [PFM::Pokemon]
    # @param tier [Integer]
    def apply_stat_boost!(pokemon, tier)
      config = Configs.zenith
      percent = config.stat_boost_percent(tier)
      return if percent <= 0

      excluded = config.stat_boost_excluded.map(&:to_sym)
      multipliers = Zenith::StatBoost::STATS.to_h { |stat| [stat, excluded.include?(stat) ? 1.0 : 1 + percent / 100.0] }
      pokemon.instance_variable_set(:@zenith_stat_boost, multipliers)
    end

    # Replaces every move blacklisted in zenith_blacklist.json ("moves") that the engine's own
    # move_set-based generation picked, with another move the same species can legitimately learn
    # (compatible = not itself blacklisted, not already known) - requested by the user
    # (2026-09-22): a blacklisted move should be swapped out, not just removed and left with a
    # shorter moveset.
    # @param pokemon [PFM::Pokemon]
    # @param creature_form [Studio::CreatureForm]
    def apply_move_blacklist!(pokemon, creature_form)
      blacklisted = pokemon.skills_set.map(&:db_symbol).select { |db_symbol| Zenith::Content.move_blacklisted?(db_symbol) }
      return if blacklisted.empty?

      blacklisted.each do |db_symbol|
        replacement = pick_replacement_move(pokemon, creature_form)
        pokemon.forget_skill(db_symbol)
        pokemon.learn_skill(replacement) if replacement
      end
    end

    # Pick a move the given Pokemon can legitimately learn (by level, tech item or tutor) that it
    # doesn't already know and that isn't itself blacklisted - prefers the highest-level move it
    # can learn by leveling up (mirrors how the engine's own move_set-based generation works),
    # falls back to any learnable-by-tech/tutor move if none is available.
    # @param pokemon [PFM::Pokemon]
    # @param creature_form [Studio::CreatureForm]
    # @return [Symbol, nil] db_symbol of the replacement move, nil if none found
    def pick_replacement_move(pokemon, creature_form)
      known = pokemon.skills_set.map(&:db_symbol)
      candidates = creature_form.move_set.reject do |move|
        known.include?(move.move) ||
          Zenith::Content.move_blacklisted?(move.move) ||
          (move.level_learnable? && move.level > pokemon.level) ||
          move.breed_learnable? || move.evolution_learnable?
      end

      by_level = candidates.select(&:level_learnable?).sort_by(&:level)
      return by_level.last.move if by_level.any?
      return candidates.sample&.move
    end

    # Pick a species (db_symbol, form) at a stage matching the current tier's evolution weights -
    # or, from Configs.zenith.full_evolution_tier onward, only species that cannot evolve any
    # further at all (fully-evolved or no evolution line), per the user's request (2026-09-22).
    # @param tier [Integer]
    # @param exclude [Array<Symbol>] species to never pick (already used in this team)
    # @return [Array(Symbol, Integer)] [db_symbol, form]
    def pick_species(tier, exclude: [])
      config = Configs.zenith
      if tier >= config.full_evolution_tier
        pool = without_species(terminal_pool, exclude)
        return pool.sample unless pool.empty?
        # Falls through to the stage-based pools below if every terminal species is already used
        # (e.g. a very small custom roster/blacklist) - better a repeated stage than no opponent.
      end

      weights = config.evolution_stage_weights(tier)
      pools = stage_pools
      # Roll a stage 0/1/2 according to the weights, falling back to stage 0 (always populated)
      # if the rolled stage happens to have no candidate in this project's Pokemon data.
      stage = weighted_pick([0, 1, 2], weights)
      pool = without_species(pools[stage], exclude)
      pool = without_species(pools[0], exclude) if pool.empty?
      # Last-resort fallback: every candidate at every stage is already used in this team (a
      # tiny custom roster) - allow a duplicate rather than crash on a nil species.
      pool = pools[stage] if pool.empty?
      pool = pools[0] if pool.empty?
      return pool.sample
    end

    # @param pool [Array<Array(Symbol, Integer)>]
    # @param exclude [Array<Symbol>]
    # @return [Array<Array(Symbol, Integer)>]
    def without_species(pool, exclude)
      return pool if exclude.empty?

      pool.reject { |db_symbol, _form| exclude.include?(db_symbol) }
    end

    # Distribute a total amount of EV points on a generated Pokemon's best offensive stat + Speed
    # @param creature_form [Studio::CreatureForm]
    # @param total [Integer]
    # @return [Array<Integer>] EV array [hp, atk, dfe, spd, ats, dfs], PSDK's :bonus format
    # @note Placeholder distribution (flagged as such in ZENITH.md) - not tuned/tested yet.
    def distribute_evs(creature_form, total)
      evs = [0, 0, 0, 0, 0, 0] # hp, atk, dfe, spd, ats, dfs
      return evs if total <= 0

      offensive_index = creature_form.base_atk >= creature_form.base_ats ? 1 : 4
      offensive_points = [(total * Configs.zenith.ev_offensive_share / 100.0).round, 252].min
      evs[offensive_index] = offensive_points

      speed_points = [total - offensive_points, 252].min
      evs[3] = speed_points

      leftover = total - offensive_points - speed_points
      evs[0] = [leftover, 252].min if leftover > 0

      return evs
    end

    # Lazily built, cached pools of [db_symbol, form] grouped by evolution stage (0 = base,
    # 1 = mid-evolution, 2 = final evolution or beyond)
    # @return [Hash{Integer => Array<Array(Symbol, Integer)>}]
    def stage_pools
      cap = Zenith::Format.level_cap
      return @stage_pools[cap] if @stage_pools&.key?(cap)

      stage_by_node = compute_evolution_stages
      pools = Hash.new { |h, k| h[k] = [] }
      stage_by_node.each { |node, stage| pools[[stage, 2].min] << node }
      @stage_pools ||= {}
      return @stage_pools[cap] = pools
    end

    # Lazily built, cached pool of every [db_symbol, form] that cannot evolve any further -
    # fully-evolved species AND species with no evolution line at all (both count as "can't
    # evolve any further" for this purpose, unlike #stage_pools which only looks at how many
    # PRE-evolutions a species has and would wrongly exclude a never-evolving species like
    # Tauros). Used by #pick_species from Configs.zenith.full_evolution_tier onward.
    # @return [Array<Array(Symbol, Integer)>]
    def terminal_pool
      cap = Zenith::Format.level_cap
      return @terminal_pool[cap] if @terminal_pool&.key?(cap)

      allowed = national_dex_species
      pool = []
      each_data_creature do |creature|
        next if creature.db_symbol == :__undef__
        next if Zenith::Content.pokemon_blacklisted?(creature.db_symbol)
        next if allowed && !allowed.include?(creature.db_symbol)

        creature.forms.each do |form|
          next unless form.evolutions.empty?
          next unless viable_moveset?(creature.db_symbol, form.form)

          pool << [creature.db_symbol, form.form]
        end
      end
      @terminal_pool ||= {}
      return @terminal_pool[cap] = pool
    end

    # Whether a (species, form) would actually have an offensive move once generated at
    # the run's level cap (Zenith::Format.level_cap; pools are cached per cap) - mirrors PFM::Pokemon's own move-learning logic
    # (moves_initialize: the 4 highest-level level-learnable moves at or below the Pokemon's
    # level), NOT just "does this species know an attack at some level". A handful of (mostly
    # unfinished alt-form) entries in this project's data have either no level-learnable moves at
    # all, or their top 4 by level are all status moves (Demolien's form 1, Patronmi's form 1,
    # Suffog, Gentlepierre - found 2026-09-23 by scanning the whole roster with this exact rule,
    # see CHANGELOG.md) - those forms would generate as a Zenith opponent with nothing but status
    # moves (or none at all), unable to ever deal damage. Excluding them here fixes every such
    # case at once instead of growing a named blacklist for each one found.
    # @param db_symbol [Symbol]
    # @param form_id [Integer]
    # @return [Boolean]
    def viable_moveset?(db_symbol, form_id)
      creature_form = data_creature_form(db_symbol, form_id)
      level_moves = creature_form.move_set.select { |m| m.level_learnable? && m.level <= Zenith::Format.level_cap }
      top4 = level_moves.sort_by(&:level).last(4)
      return top4.any? { |m| %w[physical special].include?(data_move(m.move).category.to_s) }
    end

    # Compute the evolution stage (0, 1, 2, 3...) of every (db_symbol, form) in the game's
    # Pokemon data, based on who evolves into whom (Studio::CreatureForm::Evolution)
    # @return [Hash{Array(Symbol, Integer) => Integer}]
    def compute_evolution_stages
      parents_of = Hash.new { |h, k| h[k] = [] }
      all_nodes = []
      allowed = national_dex_species

      each_data_creature do |creature|
        next if creature.db_symbol == :__undef__
        next if Zenith::Content.pokemon_blacklisted?(creature.db_symbol)
        next if allowed && !allowed.include?(creature.db_symbol)

        creature.forms.each do |form|
          next unless viable_moveset?(creature.db_symbol, form.form)

          node = [creature.db_symbol, form.form]
          all_nodes << node
          form.evolutions.each do |evolution|
            parents_of[[evolution.db_symbol, evolution.form]] << node
          end
        end
      end

      stage_cache = {}
      compute_stage = lambda do |node, visiting = []|
        next stage_cache[node] if stage_cache.key?(node)
        next 0 if visiting.include?(node) # defensive: break any accidental cycle

        parents = parents_of[node]
        stage = parents.empty? ? 0 : 1 + parents.map { |parent| compute_stage.call(parent, visiting + [node]) }.max
        stage_cache[node] = stage
      end

      all_nodes.each { |node| compute_stage.call(node) }
      return stage_cache
    end

    # db_symbols of every creature listed in the "national" dex - i.e. the game's actual roster
    # of ~245 Fakemon. Several unrelated official Pokemon (Arceus, Aggron...) exist as loose
    # Data/Studio/pokemon/*.json files in this project but aren't part of any dex and are missing
    # battle sprites (confirmed 2026-09-22: Arceus has no front/back battler graphic at all,
    # showed up as an invisible opponent in a real test) - restricting generation to the dex
    # excludes them automatically, no need to blacklist them one by one.
    # @return [Array<Symbol>, nil] nil if the dex couldn't be loaded (generation falls back to
    #   using every creature in the game's data, unfiltered)
    def national_dex_species
      return @national_dex_species if defined?(@national_dex_species)

      @national_dex_species = data_dex(:national).creatures.map(&:db_symbol)
    rescue StandardError
      @national_dex_species = nil
    end

    # Pick one value from `choices` using parallel `weights` (does not need to sum to 1)
    # @param choices [Array]
    # @param weights [Array<Float>]
    # @return [Object]
    def weighted_pick(choices, weights)
      total = weights.sum
      return choices.sample if total <= 0

      roll = rand * total
      choices.each_with_index do |choice, index|
        roll -= weights[index]
        return choice if roll <= 0
      end
      return choices.last
    end
  end
end
