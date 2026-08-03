# Sphinx configuration for the Apple Foundation Models Workbench docs site.
#
# Local build:  pip install -r docs/requirements.txt
#               just docs          (sphinx-build -W → docs/_build/html)
#               just docs-serve    (build + http://localhost:8000)
#
# Deployed to GitHub Pages by .github/workflows/docs.yml on pushes to main.

project = "Apple Foundation Models Workbench"
author = "Michael Wheeler"
copyright = "2026, Michael Wheeler"

extensions = [
    "myst_parser",        # pages are Markdown (MyST), same dialect as the repo docs
    "sphinx_design",      # grids / cards on the landing page
    "sphinx_copybutton",  # copy button on code blocks
]

myst_enable_extensions = [
    "colon_fence",  # ::: fences so directives read naturally in Markdown
    "deflist",
    "dollarmath",   # $…$ math, should any page ever need it
    "tasklist",
]
myst_heading_anchors = 3

exclude_patterns = ["_build", "Thumbs.db", ".DS_Store"]

html_theme = "furo"
html_title = project
html_static_path = ["_static"]
html_css_files = ["custom.css"]
html_logo = "_static/logo.png"
html_favicon = "_static/favicon.png"
html_baseurl = "https://mikewheel.github.io/apple-foundation-models-workbench/"

# Accent colors picked from the ReasoningLab app icon's green.
html_theme_options = {
    "source_repository": "https://github.com/mikewheel/apple-foundation-models-workbench/",
    "source_branch": "main",
    "source_directory": "docs/",
    "light_css_variables": {
        "color-brand-primary": "#128145",
        "color-brand-content": "#128145",
    },
    "dark_css_variables": {
        "color-brand-primary": "#57d377",
        "color-brand-content": "#57d377",
    },
}
