local Model = require("data.model")
local Albums, Album = Model:extend("albums", {primaryKey = "id"})

function Album:play() self:update({plays = self.plays + 1}) end

return Albums
