<?xml version="1.0" encoding="UTF-8"?>
<ncl xmlns="http://www.ncl.org.br/NCL3.0/EDTVProfile" id="sondaQuiel">
 <head>
  <regionBase>
   <region id="rApp" left="0" top="0" width="100%" height="100%" zIndex="1" />
  </regionBase>
  <descriptorBase>
   <descriptor id="dApp" region="rApp" focusIndex="1" />
  </descriptorBase>
 </head>
 <body id="appBody">
  <port id="iniciar" component="controller" />
  <media id="controller" src="sonda.lua" type="application/x-ginga-NCLua" descriptor="dApp" />
  <media id="configuracoes" type="application/x-ginga-settings">
   <property name="service.currentFocus" value="1" />
  </media>
 </body>
</ncl>
