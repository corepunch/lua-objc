-- The one frame of a scrolling page. With `edgeToEdge` its content spans the
-- window, for pages of horizontal shelves: a shelf scrolls under the page's
-- margins, and what is not a shelf pads itself.
return {props = {edgeToEdge = "bool"}, data = function(props) return {edgeToEdge = props.edgeToEdge == true} end}
