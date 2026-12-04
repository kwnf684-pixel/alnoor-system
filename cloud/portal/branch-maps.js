export function branchMapUrls(latitude,longitude){
 if(latitude==null||longitude==null||String(latitude).trim()===''||String(longitude).trim()==='')return null;
 const lat=Number(latitude),lon=Number(longitude);
 if(!Number.isFinite(lat)||!Number.isFinite(lon)||Math.abs(lat)>85||Math.abs(lon)>180||(lat===0&&lon===0))return null;
 const point=[lat,lon].join(','),map=new URL('https://www.openstreetmap.org/export/embed.html');
 map.searchParams.set('bbox',[Math.max(-180,lon-.008),Math.max(-85,lat-.005),Math.min(180,lon+.008),Math.min(85,lat+.005)].join(','));
 map.searchParams.set('layer','mapnik');map.searchParams.set('marker',point);
 const directions=new URL('https://www.google.com/maps/dir/');directions.searchParams.set('api','1');directions.searchParams.set('destination',point);directions.searchParams.set('travelmode','driving');
 return {map:map.href,directions:directions.href};
}
