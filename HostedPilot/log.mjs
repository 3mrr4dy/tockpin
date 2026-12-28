// One line per event that says how the service is doing. Never pass an ID, address, title or token:
// invocation logs are off for the same reason.
export const log = (event,fields={}) => console.log(JSON.stringify({event,...fields}));
export const problem = (event,error) => console.error(JSON.stringify({event,
  error:String(error?.message ?? error).replace(/[a-f0-9]{32,}/g,"…").slice(0,200)}));
