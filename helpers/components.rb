module ComponentHelpers
  def component(name, **locals)
    erb :"components/_#{name}", layout: false, locals: locals
  end

  def icon(name, modifiers = nil)
    %(<span class="icon #{modifiers}" aria-hidden="true">#{name}</span>)
  end

  def line_style(line)
    colors = Ride.color_for(line)
    "--line-bg: #{colors[:bg]}; --line-fg: #{colors[:text]}"
  end

  def line_badge(line, size: nil)
    modifier = "line-badge--#{size}" if size
    %(<span class="line-badge #{modifier}" style="#{line_style(line)}">#{line.to_i}</span>)
  end
end
