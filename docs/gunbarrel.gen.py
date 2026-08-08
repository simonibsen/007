#!/usr/bin/env python3
"""Generate the 007 gun-barrel banner SVG: spiral rifling, a bright bore, and an
original (generic) shooter silhouette — an homage to the motif, not the film asset."""
import math, os

CX, CY = 160, 150
R_IN, R_OUT = 56, 120
TWIST = math.radians(58)   # how far each groove wraps from inner to outer
N_GROOVES = 22
N_PTS = 16

def groove_d():
    pts = []
    for i in range(N_PTS):
        t = i / (N_PTS - 1)
        r = R_IN + (R_OUT - R_IN) * t
        phi = TWIST * t                     # twist grows with radius -> spiral
        pts.append((r * math.sin(phi), -r * math.cos(phi)))
    return "M %.2f,%.2f " % pts[0] + " ".join("L %.2f,%.2f" % p for p in pts[1:])

D = groove_d()
step = 360 // N_GROOVES
grooves = "\n".join(
    '      <path d="%s" transform="rotate(%d)"/>' % (D, a)
    for a in range(0, 360, step)
)

# Original generic shooter silhouette (profile, two-handed stance, facing right),
# built from primitives so it's clearly our own shape, not the trademarked figure.
FIGURE = '''    <g fill="#0a0a0c" stroke="#0a0a0c" stroke-width="8" stroke-linecap="round" stroke-linejoin="round">
      <circle cx="-4" cy="-35" r="9" stroke="none"/>            <!-- head -->
      <path d="M-4,-24 L-5,5"/>                                 <!-- torso -->
      <path d="M-5,5 L-17,39"/>                                 <!-- back leg -->
      <path d="M-5,5 L10,40"/>                                  <!-- front leg (braced) -->
      <path d="M-4,-20 L15,-13"/>                               <!-- support arm -->
      <path d="M-4,-20 L23,-23"/>                               <!-- gun arm -->
      <path d="M23,-23 L39,-24" stroke-width="6"/>              <!-- barrel -->
      <path d="M26,-23 L24,-14" stroke-width="6"/>              <!-- grip -->
    </g>'''

SVG = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 300" width="900" height="300"
     role="img" aria-label="007 — license to operate. A sandboxed Claude Code agent fleet.">
  <defs>
    <radialGradient id="glow" cx="50%" cy="50%" r="50%">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="1"/>
      <stop offset="52%" stop-color="#eef0f5" stop-opacity="0.72"/>
      <stop offset="100%" stop-color="#0b0b0d" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="vig" cx="16%" cy="50%" r="100%">
      <stop offset="52%" stop-color="#0b0b0d" stop-opacity="0"/>
      <stop offset="100%" stop-color="#000000" stop-opacity="0.6"/>
    </radialGradient>
  </defs>

  <rect width="900" height="300" fill="#0b0b0d"/>
  <rect width="900" height="300" fill="url(#vig)"/>

  <!-- Gun-barrel iris: an original homage to the motif, not the film asset. -->
  <g transform="translate({CX},{CY})">
    <circle r="126" fill="none" stroke="#17181d" stroke-width="18"/>
    <circle r="126" fill="none" stroke="#b11226" stroke-width="2.4" opacity="0.85"/>

    <!-- rifling: spiral grooves, slowly turning like a bore -->
    <g fill="none" stroke="#d7d9de" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">
{grooves}
      <animateTransform attributeName="transform" type="rotate" from="0" to="360" dur="40s" repeatCount="indefinite"/>
    </g>

    <circle r="100" fill="none" stroke="#3c3e46" stroke-width="1"/>
    <circle r="74"  fill="none" stroke="#585a63" stroke-width="1"/>
    <circle r="126" fill="none" stroke="#e8e8ea" stroke-width="1.5"/>

    <!-- bright bore + backlit shooter silhouette -->
    <circle r="92" fill="url(#glow)"/>
{FIGURE}
  </g>

  <!-- Wordmark -->
  <g font-family="'Helvetica Neue',Arial,sans-serif">
    <text x="346" y="74"  font-size="19"  font-weight="600" letter-spacing="8" fill="#b11226">LICENSE TO OPERATE</text>
    <text x="342" y="192" font-size="140" font-weight="800" letter-spacing="3" fill="#ececee">007</text>
    <text x="348" y="230" font-size="18"  letter-spacing="0.3" fill="#9a9ba2">A sandboxed Claude Code agent fleet — run</text>
    <text x="348" y="258" font-size="18"  letter-spacing="0.3" fill="#9a9ba2"><tspan font-family="ui-monospace,Menlo,Consolas,monospace" fill="#cfd2d8">--dangerously-skip-permissions</tspan>, safely.</text>
  </g>
</svg>
'''

out = os.path.expanduser("~/src/007/docs/gunbarrel.svg")
with open(out, "w") as f:
    f.write(SVG)
print("wrote", out)
