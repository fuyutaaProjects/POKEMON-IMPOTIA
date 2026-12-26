# Zenith plugin - base stat boost for generated opponents at high tiers (user request 2026-09-23):
# from the tiers listed in Configs.zenith.stat_boost_tiers (default 50 / 60 / 80 / 100) an opponent's
# BASE stats are raised by the matching Configs.zenith.stat_boost_percents (5 / 10 / 15 / 20 %),
# except the stats in Configs.zenith.stat_boost_excluded (Speed by default, to stay realistic).
#
# Implemented by overriding the six `base_*` readers (PFM::Pokemon#base_hp/atk/dfe/spd/ats/dfs, which
# every stat formula goes through) only for Pokemon carrying a `@zenith_stat_boost` multiplier hash
# (set by Zenith::OpponentGenerator). PFM::PokemonBattler copies just a fixed list of ivars from its
# original Pokemon (COPIED_PROPERTIES) and overrides `base_hp` itself, so it reads the multipliers
# from `@original` instead - see #zenith_stat_boost. Player Pokemon never carry the hash, so they
# are untouched.
module Zenith
  module StatBoost
    STATS = %i[hp atk dfe spd ats dfs].freeze
    LABELS = {hp: 'PV', atk: 'Attaque', dfe: 'Defense', spd: 'Vitesse', ats: 'Attaque Spe', dfs: 'Defense Spe'}.freeze

    # @return [Hash{Symbol => Float}, nil] stat multipliers, nil for a normal Pokemon
    def zenith_stat_boost
      boost = instance_variable_defined?(:@zenith_stat_boost) ? @zenith_stat_boost : nil
      return boost if boost

      original = instance_variable_defined?(:@original) ? @original : nil
      return original.zenith_stat_boost if original.respond_to?(:zenith_stat_boost)

      return nil
    end

    STATS.each do |stat|
      define_method(:"base_#{stat}") do
        value = super()
        multiplier = zenith_stat_boost&.[](stat)
        next multiplier ? (value * multiplier).round : value
      end
    end
  end

  # PFM::PokemonBattler defines its own base_hp, which would otherwise win over the module prepended
  # to its superclass.
  module StatBoostBattler
    def base_hp
      value = super
      multiplier = zenith_stat_boost&.[](:hp)
      return multiplier ? (value * multiplier).round : value
    end
  end
end

PFM::Pokemon.prepend(Zenith::StatBoost)
PFM::PokemonBattler.prepend(Zenith::StatBoostBattler)
