// Example for qa_api.js: QA Captain hosts a crew ride in "Nandi Dawn Riders" (pillion seats on), QA Rookie asks.
// Then in the app (signed in as QA Captain): Community -> Nandi Dawn Riders -> Rides -> the ride -> Requests and roster.
module.exports = async ({ call, login }) => {
  const C = await login('qa.captain@coroute.test'), R = await login('qa.rookie@coroute.test');
  const crew = (await call('GET', '/crews', null, C)).j.crews.find((c) => /Nandi/.test(c.name));
  const mk = await call('POST', `/crews/${crew.crewId}/rides`, { title: 'Sunrise to Nandi', meetName: 'Hebbal flyover', destName: 'Nandi Hills top', startAt: Date.now() + 19 * 86400000, rideKind: 'together', audience: 'members', seats: 20, approval: 'auto', waitlist: true, pillionSeats: true }, C);
  console.log('host creates ride:', mk.s);
  const ride = (await call('GET', `/crews/${crew.crewId}/rides`, null, R)).j.rides.find((x) => /Sunrise/.test(x.title));
  console.log('rookie asks:', (await call('POST', `/crews/${crew.crewId}/rides/${ride.rideId}/ask`, { ticks: { gear: true, papers: true, rain: true } }, R)).s);
};
