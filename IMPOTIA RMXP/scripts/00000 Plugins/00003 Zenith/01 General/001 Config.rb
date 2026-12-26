# Zenith plugin - settings.
# Design reference: pokemon UMPOTIA DEV/md/ZENITH.md (sections 3-4 for the formulas below).
module Configs
  module Project
    class Zenith
      # Number of streak tiers before difficulty/ZP reward caps out
      # @return [Integer]
      attr_accessor :tier_count

      # Level every player Pokemon is temporarily rescaled to for the duration of a Zenith run
      # (restored automatically on exit, win or lose)
      # @return [Integer]
      attr_accessor :level_cap

      # Second level cap the player can pick when registering (same rules as #level_cap: level of
      # every opponent AND cap the player's Pokemon are scaled down to) - 2026-09-23.
      # @return [Integer]
      attr_accessor :level_cap_high

      # Total EV points distributed on a generated opponent at the last tier (tier_count)
      # Ramps from 0 at tier 1 to this value at tier_count, see #ev_total
      # @return [Integer]
      attr_accessor :ev_total_max

      # Trainer AI tier ("ai" field of TrainerBattleSetup) at tier 1 and at tier_count
      # @return [Integer]
      attr_accessor :ai_tier_min
      # @return [Integer]
      attr_accessor :ai_tier_max

      # From this tier onward, generated opponents are ONLY species that cannot evolve any
      # further (fully-evolved species, or species with no evolution line at all) - a hard floor
      # on top of the smooth base/mid/final ramp used below it (see #evolution_stage_weights),
      # requested by the user (2026-09-22) so the tournament stops handing out mid-evolutions/
      # never-evolved-yet Pokemon past a certain point.
      # @return [Integer]
      attr_accessor :full_evolution_tier

      # Chance (%) that a generated opponent holds a battle item, at tier_count
      # Ramps from 0% at tier 1 to this value at tier_count, see #held_item_chance
      # @return [Integer]
      attr_accessor :held_item_chance_max

      # ZP (Zenith Points) reward for a win at tier 1 and at tier_count
      # @return [Integer]
      attr_accessor :zp_reward_min
      # @return [Integer]
      attr_accessor :zp_reward_max

      # Every how many won fights in a row the Organisateur might go on a talkie-walkie tangent
      # (see md/ZENITH_DIALOGUES.md #10) - streak multiples of this value (5, 10, 15...) are
      # candidates, each rolled independently against #organizer_tangent_chance.
      # @return [Integer]
      attr_accessor :pause_every

      # Chance (0-100) that a tangent actually happens on an eligible streak multiple
      # @return [Integer]
      attr_accessor :organizer_tangent_chance

      # Chance (0-100) that the Organisateur blames the Assistante after exactly 1 isolated loss
      # (see md/ZENITH_DIALOGUES.md #11) - after 2+ losses in a row it's systematic (100%),
      # not configurable here.
      # @return [Integer]
      attr_accessor :organizer_blame_chance

      # Chance (0-100) that, after a defeat, the Assistante reminds the player of the ZP they can
      # spend in the shop (only if they can afford at least one item) - 2026-09-23.
      # @return [Integer]
      attr_accessor :shop_hint_chance

      # Base stat boost of generated opponents at high tiers (2026-09-23): the boost applied is the
      # percent of the HIGHEST tier in #stat_boost_tiers that is <= the current tier (0 below the
      # first). Parallel arrays: stat_boost_tiers[i] -> stat_boost_percents[i].
      # @return [Array<Integer>]
      attr_accessor :stat_boost_tiers
      # @return [Array<Integer>]
      attr_accessor :stat_boost_percents
      # Stats never boosted (hp atk dfe spd ats dfs) - Speed by default, to stay realistic.
      # @return [Array<String>]
      attr_accessor :stat_boost_excluded

      # A generated opponent keeps at least this many attacking (physical/special) moves: status
      # moves are swapped for the best available attack when it has fewer (2026-09-23, some species
      # only had 1 attack). 0 disables the check.
      # @return [Integer]
      attr_accessor :min_attacking_moves

      # Chat-window colors (PSDK text color ids) of the speakers and of the narration lines
      # (2026-09-23, previously hard-coded; the speaker NAMES are in zenith_dialogues.json "ui_texts").
      # @return [Integer]
      attr_accessor :organizer_color
      # @return [Integer]
      attr_accessor :assistant_color
      # @return [Integer]
      attr_accessor :narration_color
      # @return [Integer]
      attr_accessor :trainer_color

      # Share (percent, 0-100) of a generated opponent's EV budget put in its best attacking stat
      # (the rest goes to Speed, up to 252 each, leftover to HP) - was hard-coded at 60.
      # @return [Integer]
      attr_accessor :ev_offensive_share

      # db_symbols of the held items a generated opponent can carry (was hard-coded).
      # @return [Array<String>]
      attr_accessor :held_item_pool

      # db_symbols of attack moves never used as a *fill-in* attack (self-KO, conditional...) (was
      # hard-coded).
      # @return [Array<String>]
      attr_accessor :unreliable_moves

      # Evolution stage curve: 3 control points [base, mid, final weights] of a quadratic Bezier over
      # the tier progress (0 at tier 1, 1 at tier_count). Default [[1,0,0],[0,1,0],[0,0,1]] gives the
      # original curve [(1-g)^2, 2g(1-g), g^2]: mostly base stages early, mid stages around the
      # middle, final stages late.
      # @return [Array<Array<Numeric>>]
      attr_accessor :evolution_curve

      def initialize
        self.tier_count           = 25
        self.level_cap             = 60
        self.level_cap_high        = 100
        self.ev_total_max          = 508
        self.ai_tier_min           = 1
        self.ai_tier_max           = 7
        self.full_evolution_tier   = 8
        self.held_item_chance_max  = 100
        self.zp_reward_min         = 10
        self.zp_reward_max         = 50
        self.pause_every             = 5
        self.organizer_tangent_chance = 40
        self.organizer_blame_chance   = 30
        self.shop_hint_chance         = 60
        self.stat_boost_tiers         = [50, 60, 80, 100]
        self.stat_boost_percents      = [5, 10, 15, 20]
        self.stat_boost_excluded      = ['spd']
        self.min_attacking_moves      = 4
        self.organizer_color          = 11
        self.assistant_color          = 15
        self.narration_color          = 18
        self.trainer_color            = 0
        self.ev_offensive_share       = 60
        self.held_item_pool           = %w[leftovers choice_band choice_scarf choice_specs life_orb focus_sash sitrus_berry assault_vest expert_belt weakness_policy]
        self.unreliable_moves         = %w[explosion self_destruct final_gambit focus_punch last_resort dream_eater belch snore sky_drop synchronoise fake_out first_impression spit_up]
        self.evolution_curve          = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
      end

      # Normalized progress along the tier curve: 0 at tier 1, 1 at tier_count and beyond (capped)
      # @param tier [Integer] current streak tier (1-based)
      # @return [Float] between 0.0 and 1.0
      def progress(tier)
        return 0.0 if tier_count <= 1

        [[tier - 1, 0].max / (tier_count - 1).to_f, 1.0].min
      end

      # Weighted probability of picking a base/mid/final evolution stage for a generated opponent
      # @param tier [Integer]
      # @return [Array<Float>] [base_weight, mid_weight, final_weight], sums to 1.0
      def evolution_stage_weights(tier)
        g = progress(tier)
        curve = evolution_curve
        curve = [[1, 0, 0], [0, 1, 0], [0, 0, 1]] unless curve.is_a?(Array) && curve.size == 3 && curve.all? { |point| point.is_a?(Array) && point.size == 3 }
        bernstein = [(1 - g)**2, 2 * g * (1 - g), g**2]
        weights = Array.new(3) { |stage| bernstein.each_with_index.sum { |b, point| b * curve[point][stage].to_f } }
        total = weights.sum
        total > 0 ? weights.map { |w| w / total } : [1.0, 0.0, 0.0]
      end

      # Total EV points to distribute on a generated opponent
      # @param tier [Integer]
      # @return [Integer]
      def ev_total(tier)
        (ev_total_max * progress(tier)).round
      end

      # Trainer AI tier for a generated opponent
      # @param tier [Integer]
      # @return [Integer]
      def ai_tier(tier)
        ai_tier_min + ((ai_tier_max - ai_tier_min) * progress(tier)).round
      end

      # Base stat boost (in percent) of a generated opponent at the given tier
      # @param tier [Integer]
      # @return [Integer] 0 below the first threshold
      def stat_boost_percent(tier)
        best = 0
        best_tier = 0
        stat_boost_tiers.zip(stat_boost_percents).each do |threshold, percent|
          next unless threshold && percent && tier >= threshold && threshold >= best_tier

          best_tier = threshold
          best = percent
        end
        best
      end

      # Chance (0-100) that a generated opponent holds a battle item
      # @param tier [Integer]
      # @return [Integer]
      def held_item_chance(tier)
        (held_item_chance_max * progress(tier)).round
      end

      # ZP reward for winning a fight at the given tier
      # @param tier [Integer]
      # @return [Integer]
      def zp_reward(tier)
        zp_reward_min + ((zp_reward_max - zp_reward_min) * progress(tier)).round
      end
    end
  end

  # @!method self.zenith
  # @return [Configs::Project::Zenith]
  register(:zenith, File.join('plugins', 'zenith_config'), :json, false, Project::Zenith)
end
